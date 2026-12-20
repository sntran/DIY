package main

// The local link to one station: a TCP session on port 6607, a login with
// the key of the device (its authKey), and reads of the state. The steps
// come from pecron-monitor (local_transport.py).
//
// The program only reads. It never sends a command that writes a setting
// (0x0013): this file has no code for one.

import (
	"bufio"
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"strconv"
	"time"
)

// Port is the TCP port of the local link.
const Port = 6607

// Session is one open link to a station.
type Session struct {
	conn  net.Conn
	r     *bufio.Reader
	key   []byte
	iv    []byte
	id    uint16
	names *Names
	// The longest wait for the next part of a state.
	partWait time.Duration
}

// Dial opens a link to the station at addr (host:port) and logs in with
// the key of the device (base64).
func Dial(addr, authKey string, names *Names, timeout time.Duration) (*Session, error) {
	key, err := base64.StdEncoding.DecodeString(authKey)
	if err != nil {
		return nil, fmt.Errorf("the key of the device is not base64: %w", err)
	}
	switch len(key) {
	case 16, 24, 32:
	default:
		return nil, fmt.Errorf("the key of the device has %d bytes, not 16, 24 or 32", len(key))
	}
	conn, err := net.DialTimeout("tcp", addr, timeout)
	if err != nil {
		return nil, err
	}
	s := &Session{conn: conn, r: bufio.NewReader(conn), key: key, names: names, partWait: 3 * time.Second}
	if err := s.login(timeout); err != nil {
		conn.Close()
		return nil, err
	}
	return s, nil
}

// SetPartWait sets the longest wait for the next part of a state. Some
// models (E3600LFP, E3800LFP) send the parts with longer gaps.
func (s *Session) SetPartWait(d time.Duration) { s.partWait = d }

func (s *Session) nextID() uint16 {
	s.id = s.id%65534 + 1
	return s.id
}

func (s *Session) send(cmd uint16, payload []byte) error {
	_, err := s.conn.Write(buildFrame(cmd, payload, s.nextID()))
	return err
}

func (s *Session) login(timeout time.Duration) error {
	s.conn.SetDeadline(time.Now().Add(timeout))
	defer s.conn.SetDeadline(time.Time{})

	// 1. Ask for the random text of the session. It is also the IV.
	if err := s.send(cmdRandom, nil); err != nil {
		return err
	}
	f, err := readFrame(s.r)
	if err != nil {
		return err
	}
	if f.cmd != cmdRandomReply {
		return fmt.Errorf("the station sent 0x%04x, not the random text", f.cmd)
	}
	var random []byte
	for _, fld := range parseFields(f.payload) {
		if fld.id == 1 && fld.kind == kindBytes {
			random = fld.bytes
			break
		}
	}
	if len(random) == 0 {
		return errors.New("the station sent no random text")
	}

	// 2. Log in: SHA-256 of "<key in hex>;<random text>", in hex.
	sum := sha256.Sum256([]byte(hex.EncodeToString(s.key) + ";" + string(random)))
	if err := s.send(cmdLogin, bytesField(2, []byte(hex.EncodeToString(sum[:])))); err != nil {
		return err
	}
	f, err = readFrame(s.r)
	if err != nil {
		return err
	}
	if f.cmd != cmdLoginReply {
		return fmt.Errorf("the station sent 0x%04x, not the result of the login", f.cmd)
	}
	for _, fld := range parseFields(f.payload) {
		if fld.kind == kindNumber && fld.num != 0 {
			return fmt.Errorf("the station refused the login (%v): check the key of the device", fld.num)
		}
	}

	iv := make([]byte, 16)
	copy(iv, random)
	s.iv = iv
	return nil
}

// Read asks for the state and collects its parts. A station can send the
// state in more than one part. It gives the fields by name, or an empty
// map when the station sent no data.
func (s *Session) Read(timeout time.Duration) (map[string]any, error) {
	if err := s.send(cmdRead, nil); err != nil {
		return nil, err
	}
	var fields []field
	wait := timeout
	for n := 0; n < 10; n++ {
		s.conn.SetReadDeadline(time.Now().Add(wait))
		f, err := readFrame(s.r)
		if err != nil {
			var ne net.Error
			if errors.As(err, &ne) && ne.Timeout() {
				break // no more parts
			}
			s.conn.SetReadDeadline(time.Time{})
			if len(fields) > 0 {
				break // keep the parts that came
			}
			return nil, err
		}
		if f.cmd == cmdReadAck {
			continue
		}
		if f.cmd != cmdReadData {
			continue
		}
		if len(f.payload) == 0 {
			continue
		}
		plain, err := s.decrypt(f.payload)
		if err != nil {
			continue
		}
		fields = append(fields, parseFields(plain)...)
		// After the first part, wait less for the next.
		wait = s.partWait
	}
	s.conn.SetReadDeadline(time.Time{})
	if len(fields) == 0 {
		return map[string]any{}, nil
	}
	return decode(fields, s.names), nil
}

func (s *Session) decrypt(data []byte) ([]byte, error) {
	if len(data)%aes.BlockSize != 0 {
		return nil, errors.New("the data is not a multiple of 16 bytes")
	}
	block, err := aes.NewCipher(s.key)
	if err != nil {
		return nil, err
	}
	out := make([]byte, len(data))
	cipher.NewCBCDecrypter(block, s.iv).CryptBlocks(out, data)
	return unpad(out)
}

func unpad(b []byte) ([]byte, error) {
	if len(b) == 0 {
		return nil, errors.New("no data")
	}
	n := int(b[len(b)-1])
	if n == 0 || n > aes.BlockSize || n > len(b) {
		return nil, errors.New("bad padding")
	}
	if !bytes.Equal(b[len(b)-n:], bytes.Repeat([]byte{byte(n)}, n)) {
		return nil, errors.New("bad padding")
	}
	return b[:len(b)-n], nil
}

// Close closes the link.
func (s *Session) Close() error { return s.conn.Close() }

func hostPort(host string) string { return net.JoinHostPort(host, strconv.Itoa(Port)) }
