package main

// The TTLV frames of the local link of a Pecron station (TCP port 6607).
// The format comes from pecron-monitor (MIT license,
// https://github.com/attractify-logan/pecron-monitor): protocol.py and
// local_transport.py.
//
// A frame: 0xAA 0xAA, the length (2 bytes, big-endian), a check byte, the
// packet id (2 bytes), the command (2 bytes), and the payload. The length
// counts the bytes after it: the check byte, the id, the command and the
// payload. After the sync word, the sender adds 0x55 after each 0xAA that
// comes before 0x55 or 0xAA (byte stuffing). The length counts the bytes
// without the stuffing.

import (
	"bufio"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math"
)

// The commands of the local link.
const (
	cmdRead        = 0x0011 // ask for the state
	cmdReadAck     = 0x0012 // the station received the ask
	cmdReadData    = 0x0014 // a part of the state (encrypted)
	cmdRandom      = 0x7032 // ask for the random text of the session
	cmdRandomReply = 0x7033
	cmdLogin       = 0x7034
	cmdLoginReply  = 0x7035
)

// The longest frame that the reader takes.
const maxFrame = 64 * 1024

// A frame after the unstuffing.
type frame struct {
	id      uint16
	cmd     uint16
	payload []byte
}

// buildFrame makes a frame with its stuffing.
func buildFrame(cmd uint16, payload []byte, id uint16) []byte {
	inner := make([]byte, 4, 4+len(payload))
	binary.BigEndian.PutUint16(inner[0:2], id)
	binary.BigEndian.PutUint16(inner[2:4], cmd)
	inner = append(inner, payload...)
	var sum byte
	for _, b := range inner {
		sum += b
	}
	raw := []byte{0xAA, 0xAA, 0, 0, sum}
	binary.BigEndian.PutUint16(raw[2:4], uint16(len(inner)+1))
	raw = append(raw, inner...)
	return stuff(raw)
}

// stuff adds a 0x55 after each 0xAA that comes before 0x55 or 0xAA, after
// the sync word.
func stuff(raw []byte) []byte {
	out := append([]byte{}, raw[:2]...)
	for i := 2; i < len(raw); i++ {
		out = append(out, raw[i])
		if i < len(raw)-1 && raw[i] == 0xAA && (raw[i+1] == 0x55 || raw[i+1] == 0xAA) {
			out = append(out, 0x55)
		}
	}
	return out
}

var errNoSync = errors.New("no sync word")

// readFrame reads one frame from r and removes the stuffing.
func readFrame(r *bufio.Reader) (frame, error) {
	// Find the sync word.
	var prev byte
	for n := 0; ; n++ {
		if n > 512 {
			return frame{}, errNoSync
		}
		b, err := r.ReadByte()
		if err != nil {
			return frame{}, err
		}
		if n > 0 && prev == 0xAA && b == 0xAA {
			break
		}
		prev = b
	}
	// More 0xAA bytes after the sync word: the frame starts at the last
	// two. The first byte of a length is never 0xAA (maxFrame).
	for {
		next, err := r.Peek(1)
		if err != nil || next[0] != 0xAA {
			break
		}
		r.ReadByte()
	}
	var body []byte
	needed := 2
	last := -1 // the sync word has no stuffing
	for len(body) < needed {
		b, err := r.ReadByte()
		if err != nil {
			if err == io.EOF {
				err = io.ErrUnexpectedEOF
			}
			return frame{}, err
		}
		if last == 0xAA && b == 0x55 {
			last = -1 // a stuffing byte
			continue
		}
		body = append(body, b)
		last = int(b)
		if needed == 2 && len(body) == 2 {
			needed = 2 + int(binary.BigEndian.Uint16(body))
			if needed > maxFrame {
				return frame{}, fmt.Errorf("frame too long: %d bytes", needed)
			}
		}
	}
	// body: length (2), check (1), id (2), cmd (2), payload.
	if len(body) < 7 {
		return frame{}, fmt.Errorf("frame too short: %d bytes", len(body))
	}
	// The reader does not check the check byte, as pecron-monitor does
	// not: no source tells that all the models compute it the same way.
	return frame{
		id:      binary.BigEndian.Uint16(body[3:5]),
		cmd:     binary.BigEndian.Uint16(body[5:7]),
		payload: body[7:],
	}, nil
}

// The kinds of a field.
const (
	kindBool = iota
	kindNumber
	kindBytes
	kindStruct
)

// A field of a payload. A struct field has the number of its parts in
// count; the parts are the next fields.
type field struct {
	id    int
	kind  int
	b     bool
	num   float64
	bytes []byte
	count int
}

// parseFields reads the fields of a payload, in order. It stops at the
// first field that it cannot read.
func parseFields(p []byte) []field {
	var out []field
	i := 0
	for i+1 < len(p) {
		tag := binary.BigEndian.Uint16(p[i : i+2])
		id := int(tag>>3) & 0x1FFF
		typ := tag & 0x07
		i += 2
		switch typ {
		case 0, 1:
			out = append(out, field{id: id, kind: kindBool, b: typ == 1})
		case 2:
			if i >= len(p) {
				return out
			}
			meta := p[i]
			i++
			neg := meta>>7 == 1
			decimals := int(meta>>3) & 0x0F
			n := int(meta&0x07) + 1
			if i+n > len(p) {
				return out
			}
			var v uint64
			for _, b := range p[i : i+n] {
				v = v<<8 | uint64(b)
			}
			i += n
			f := float64(v)
			if decimals > 0 {
				f /= math.Pow10(decimals)
			}
			if neg {
				f = -f
			}
			out = append(out, field{id: id, kind: kindNumber, num: f})
		case 3, 5:
			if i+2 > len(p) {
				return out
			}
			n := int(binary.BigEndian.Uint16(p[i : i+2]))
			i += 2
			if i+n > len(p) {
				return out
			}
			out = append(out, field{id: id, kind: kindBytes, bytes: append([]byte{}, p[i:i+n]...)})
			i += n
		case 4:
			if i+2 > len(p) {
				return out
			}
			n := int(binary.BigEndian.Uint16(p[i : i+2]))
			i += 2
			out = append(out, field{id: id, kind: kindStruct, count: n})
		default:
			return out
		}
	}
	return out
}

// bytesField makes a field of bytes (type 3).
func bytesField(id int, data []byte) []byte {
	out := make([]byte, 4, 4+len(data))
	binary.BigEndian.PutUint16(out[0:2], uint16(id<<3)&0xFFF8|3)
	binary.BigEndian.PutUint16(out[2:4], uint16(len(data)))
	return append(out, data...)
}
