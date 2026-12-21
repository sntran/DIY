package main

import (
	"bufio"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"net"
	"sync"
	"testing"
	"time"
)

// A fake station on the local link, as the protocol of pecron-monitor
// tells it. It answers the login, and each read with an ACK and the
// parts of the state, encrypted.
type fakeStation struct {
	t        *testing.T
	ln       net.Listener
	key      []byte
	random   string
	parts    [][]byte // the plain payload of each part of a state
	mu       sync.Mutex
	reads    int
	writes   int  // frames with a command that writes (0x0013)
	emptyAt  int  // the read (from 1) that gets no data; 0 for none
	emptyAll bool // each read gets no data
	badLogin bool
	// After an empty read, the station sends the state by itself, with
	// one other message first; or it closes the link.
	pushAfterEmpty, closeAfterEmpty bool
	// The answer to a write: "apply" (the field changes), "ignore" (the
	// station takes it, and the field does not change), "refuse", or
	// "silent" (no result).
	onWrite  string
	plainRes bool           // the result of a write is not encrypted
	changed  map[int][]byte // the fields that writes changed
	written  []byte         // the plain payload of the last write
}

// The tests do not wait after a login, or before a second ask.
func init() {
	firstReadWait, retryWait, listenWait = time.Millisecond, time.Millisecond, 50*time.Millisecond
}

func newFakeStation(t *testing.T, parts ...[]byte) *fakeStation {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeStation{t: t, ln: ln, key: []byte("0123456789abcdef"), random: "R4nd0mT3xt", parts: parts}
	go f.serve()
	t.Cleanup(func() { ln.Close() })
	return f
}

func (f *fakeStation) counts() (reads, writes int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.reads, f.writes
}

func (f *fakeStation) authKey() string { return base64.StdEncoding.EncodeToString(f.key) }
func (f *fakeStation) addr() string    { return f.ln.Addr().String() }

func (f *fakeStation) serve() {
	for {
		c, err := f.ln.Accept()
		if err != nil {
			return
		}
		go f.handle(c)
	}
}

func (f *fakeStation) handle(c net.Conn) {
	defer c.Close()
	r := bufio.NewReader(c)
	iv := make([]byte, 16)
	copy(iv, f.random)
	for {
		fr, err := readFrame(r)
		if err != nil {
			return
		}
		switch fr.cmd {
		case cmdRandom:
			c.Write(buildFrame(cmdRandomReply, bytesField(1, []byte(f.random)), fr.id))
		case cmdLogin:
			sum := sha256.Sum256([]byte(hex.EncodeToString(f.key) + ";" + f.random))
			want := hex.EncodeToString(sum[:])
			ok := false
			for _, fld := range parseFields(fr.payload) {
				if fld.id == 2 && string(fld.bytes) == want {
					ok = true
				}
			}
			result := 0
			if !ok || f.badLogin {
				result = 1
			}
			c.Write(buildFrame(cmdLoginReply, numberField(3, result, 0), fr.id))
		case cmdRead:
			f.mu.Lock()
			f.reads++
			empty := f.reads == f.emptyAt || f.emptyAll
			f.mu.Unlock()
			c.Write(buildFrame(cmdReadAck, nil, fr.id))
			if empty {
				f.mu.Lock()
				push, close := f.pushAfterEmpty, f.closeAfterEmpty
				f.mu.Unlock()
				if close && f.reads >= 2 {
					time.Sleep(150 * time.Millisecond)
					return
				}
				if push && f.reads >= 2 {
					time.Sleep(150 * time.Millisecond)
					c.Write(buildFrame(0x7777, []byte("hi"), 0))
					for _, p := range f.parts {
						c.Write(buildFrame(cmdReadData, encrypt(f.key, iv, p), 0))
					}
				}
				continue
			}
			f.mu.Lock()
			parts := append([][]byte{}, f.parts...)
			for _, b := range f.changed {
				parts[0] = append(append([]byte{}, parts[0]...), b...)
			}
			f.mu.Unlock()
			for _, p := range parts {
				c.Write(buildFrame(cmdReadData, encrypt(f.key, iv, p), fr.id))
			}
		case cmdWrite:
			block, _ := aes.NewCipher(f.key)
			plain := make([]byte, len(fr.payload))
			cipher.NewCBCDecrypter(block, iv).CryptBlocks(plain, fr.payload)
			plain, _ = unpad(plain)
			f.mu.Lock()
			f.writes++
			f.written = plain
			mode := f.onWrite
			if mode == "" || mode == "apply" {
				if f.changed == nil {
					f.changed = map[int][]byte{}
				}
				fl := parseFields(plain)
				if len(fl) == 1 {
					f.changed[fl[0].id] = plain
				}
			}
			plainRes := f.plainRes
			f.mu.Unlock()
			res := numberField(1, 0, 0)
			if mode == "refuse" {
				res = numberField(1, 1, 0)
			}
			switch {
			case mode == "silent":
			case plainRes:
				c.Write(buildFrame(cmdWriteResult, res, fr.id))
			default:
				c.Write(buildFrame(cmdWriteResult, encrypt(f.key, iv, res), fr.id))
			}
		}
	}
}

func encrypt(key, iv, plain []byte) []byte {
	block, _ := aes.NewCipher(key)
	p := pad(plain)
	out := make([]byte, len(p))
	cipher.NewCBCEncrypter(block, iv).CryptBlocks(out, p)
	return out
}

// numberField makes a number field (type 2), with decimals.
func numberField(id int, v int, decimals int) []byte {
	neg := 0
	if v < 0 {
		neg, v = 1, -v
	}
	var mag []byte
	for x := v; x > 0; x >>= 8 {
		mag = append([]byte{byte(x)}, mag...)
	}
	if len(mag) == 0 {
		mag = []byte{0}
	}
	out := make([]byte, 2)
	binary.BigEndian.PutUint16(out, uint16(id<<3|2))
	out = append(out, byte(neg<<7|decimals<<3|(len(mag)-1)))
	return append(out, mag...)
}

func boolField(id int, v bool) []byte {
	out := make([]byte, 2)
	t := 0
	if v {
		t = 1
	}
	binary.BigEndian.PutUint16(out, uint16(id<<3|t))
	return out
}

func structField(id, count int) []byte {
	out := make([]byte, 4)
	binary.BigEndian.PutUint16(out[0:2], uint16(id<<3|4))
	binary.BigEndian.PutUint16(out[2:4], uint16(count))
	return out
}

func join(parts ...[]byte) []byte {
	var out []byte
	for _, p := range parts {
		out = append(out, p...)
	}
	return out
}

// An F5000LFP-like state in two parts.
func f5000Parts() [][]byte {
	first := join(
		numberField(1, 44, 0),  // battery 44 %
		numberField(4, 401, 0), // in 401 W
		numberField(5, 354, 0), // out 354 W
		numberField(2, 139, 0), // remain 139 min
		boolField(40, true),    // AC on
		boolField(38, false),   // DC off
		structField(35, 3),     // host packet
		numberField(2, 525, 1), // 52.5 V
		numberField(3, -68, 1), // -6.8 A
		numberField(4, 26, 0),  // 26 °C
	)
	second := join(
		structField(28, 1), numberField(1, 401, 0), // solar 401 W
		structField(31, 2), numberField(2, 1205, 1), numberField(4, 354, 0),
		structField(36, 2), // two packs
		structField(36, 3), numberField(1, 1, 0), numberField(2, 1, 0), numberField(6, 80, 0),
		structField(36, 3), numberField(1, 2, 0), numberField(2, 0, 0), numberField(6, 0, 0),
		numberField(77, 7, 0), // a field with no known name
	)
	return [][]byte{first, second}
}
