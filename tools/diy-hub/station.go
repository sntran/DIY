package main

// The local link to one station: a TCP session on port 6607, a login with
// the key of the device (its authKey), and reads of the state. The steps
// come from pecron-monitor (local_transport.py).
//
// A write (0x0013) sets one field, for example the AC outlets. The hub
// writes only on a command of a person (command.go) or a rule that the
// person set (rules.go).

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
	"strings"
	"sync"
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
	// The first read waited after the login, and an empty read was asked
	// again.
	settled, retried bool
	// What the station sent to the last read, in words, when it sent no
	// data.
	note string
	// The address of the station, and the fields of its answer to the
	// login, in words.
	addr, loginNote string
}

// The wait before the first read after the login, and before a second
// ask after an empty read, as in pecron-monitor (local_transport.py): a
// station can close the link or send nothing on a read right after the
// login.
var (
	firstReadWait = 500 * time.Millisecond
	retryWait     = time.Second
)

// A test for a station that sends no data to a read: the hub keeps the
// session open for listenWait and records all that the station sends by
// itself. Some stations with the same Wi-Fi module send their state
// without an ask. The hub does this test one time for each station, and
// keeps the result in the problem of the station.
var (
	listenWait = 3 * time.Minute
	listened   sync.Map // address -> result in words
)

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
	s := &Session{conn: conn, r: bufio.NewReader(conn), key: key, names: names, partWait: 3 * time.Second, addr: addr}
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
	login := parseFields(f.payload)
	for _, fld := range login {
		if fld.kind == kindNumber && fld.num != 0 {
			return fmt.Errorf("the station refused the login (%v): check the key of the device", fld.num)
		}
	}
	s.loginNote = fieldsNote(login)

	iv := make([]byte, 16)
	copy(iv, random)
	s.iv = iv
	return nil
}

// Read asks for the state and collects its parts. A station can send the
// state in more than one part. It gives the fields by name, or an empty
// map when the station sent no data.
func (s *Session) Read(timeout time.Duration) (map[string]any, error) {
	if !s.settled {
		s.settled = true
		time.Sleep(firstReadWait)
	}
	fields, err := s.readOnce(timeout)
	if err == nil && len(fields) == 0 && !s.retried {
		s.retried = true
		time.Sleep(retryWait)
		fields, err = s.readOnce(timeout)
	}
	if err != nil {
		return nil, err
	}
	if len(fields) == 0 {
		fields = s.listenOnce()
	}
	if len(fields) == 0 {
		return map[string]any{}, nil
	}
	return decode(fields, s.names), nil
}

// listenOnce does the listen test one time for each station. It adds the
// result to the note of the read, and gives the fields that the station
// sent by itself.
func (s *Session) listenOnce() []field {
	if v, ok := listened.Load(s.addr); ok {
		s.note += "; " + v.(string)
		return nil
	}
	fields, result := s.listen(listenWait)
	result += "; the login answer was " + s.loginNote
	listened.Store(s.addr, result)
	s.note += "; " + result
	return fields
}

// listen keeps the session open for d, and records all that the station
// sends. It stops early when a state with data came.
func (s *Session) listen(d time.Duration) ([]field, string) {
	start := time.Now()
	deadline := start.Add(d)
	defer s.conn.SetReadDeadline(time.Time{})
	counts := map[uint16]int{}
	var order []uint16
	var fields []field
	opened := 0
	end := "the link stayed open"
	for time.Now().Before(deadline) {
		s.conn.SetReadDeadline(deadline)
		f, err := readFrame(s.r)
		if err != nil {
			var ne net.Error
			if !errors.As(err, &ne) || !ne.Timeout() {
				end = fmt.Sprintf("the station closed the link after %d s", int(time.Since(start).Seconds()))
			}
			break
		}
		if counts[f.cmd] == 0 {
			order = append(order, f.cmd)
		}
		counts[f.cmd]++
		if len(f.payload) > 0 && len(f.payload)%aes.BlockSize == 0 {
			if plain, err := s.decrypt(f.payload); err == nil {
				opened++
				if f.cmd == cmdReadData {
					fields = append(fields, parseFields(plain)...)
				}
			}
		}
		if len(fields) > 0 {
			// Wait a short time for more parts of the state.
			deadline = time.Now().Add(s.partWait)
		}
	}
	minutes := "in " + waitText(d) + " of waiting"
	if len(order) == 0 {
		return nil, minutes + " it sent nothing, and " + end
	}
	var sent []string
	for _, c := range order {
		sent = append(sent, fmt.Sprintf("0x%04x ×%d", c, counts[c]))
	}
	return fields, fmt.Sprintf("%s it sent %s (%d that the key opens), and %s",
		minutes, strings.Join(sent, ", "), opened, end)
}

// waitText gives a wait in words: "3 minutes" or "50 ms".
func waitText(d time.Duration) string {
	if d >= time.Minute && d%time.Minute == 0 {
		return fmt.Sprintf("%d minutes", d/time.Minute)
	}
	return d.String()
}

// fieldsNote gives fields in words, for example "1=0, 2=(4 bytes)".
func fieldsNote(fields []field) string {
	if len(fields) == 0 {
		return "empty"
	}
	var out []string
	for _, f := range fields {
		switch f.kind {
		case kindNumber:
			out = append(out, fmt.Sprintf("%d=%v", f.id, f.num))
		case kindBool:
			out = append(out, fmt.Sprintf("%d=%v", f.id, f.b))
		default:
			out = append(out, fmt.Sprintf("%d=(%d bytes)", f.id, len(f.bytes)))
		}
	}
	return strings.Join(out, ", ")
}

// Note tells what the station sent to the last read with no data: the
// problem of the station on the page of the hub and in DIY.
func (s *Session) Note() string { return s.note }

// readOnce asks for the state one time, and collects its parts.
func (s *Session) readOnce(timeout time.Duration) ([]field, error) {
	if err := s.send(cmdRead, nil); err != nil {
		return nil, err
	}
	var fields []field
	var acks, empty, closed, other int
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
			acks++
			continue
		}
		if f.cmd != cmdReadData {
			other++
			continue
		}
		if len(f.payload) == 0 {
			empty++
			continue
		}
		plain, err := s.decrypt(f.payload)
		if err != nil {
			closed++
			continue
		}
		fields = append(fields, parseFields(plain)...)
		// After the first part, wait less for the next.
		wait = s.partWait
	}
	s.conn.SetReadDeadline(time.Time{})
	s.note = readNote(acks, empty, closed, other)
	return fields, nil
}

// readNote tells, in words, what a station sent to a read with no data.
func readNote(acks, empty, closed, other int) string {
	text := "it answered the ask"
	if acks == 0 {
		text = "it did not answer the ask"
	}
	var sent []string
	if empty > 0 {
		sent = append(sent, fmt.Sprintf("%d empty parts", empty))
	}
	if closed > 0 {
		sent = append(sent, fmt.Sprintf("%d parts that the key does not open", closed))
	}
	if other > 0 {
		sent = append(sent, fmt.Sprintf("%d other messages", other))
	}
	if len(sent) == 0 {
		return text + " and sent no parts"
	}
	return text + ", and sent " + strings.Join(sent, ", ")
}

// errRefused: the station answered a write with an error.
var errRefused = errors.New("the station refused the change")

// errNoResult: the station gave no result for a write.
var errNoResult = errors.New("the station gave no result for the change")

// Write sets one field (its id in the data model) to a bool or a whole
// number, and waits for the result of the station (0x7036). A station
// can answer with the result encrypted or plain (pecron-monitor, issue
// 125). A result of 0 tells only that the station took the frame: the
// caller reads the field again to know that it changed.
func (s *Session) Write(id int, v any, timeout time.Duration) error {
	plain, err := writePayload(id, v)
	if err != nil {
		return err
	}
	sealed, err := s.encrypt(plain)
	if err != nil {
		return err
	}
	if err := s.send(cmdWrite, sealed); err != nil {
		return err
	}
	deadline := time.Now().Add(timeout)
	defer s.conn.SetReadDeadline(time.Time{})
	for n := 0; n < 20; n++ {
		s.conn.SetReadDeadline(deadline)
		f, err := readFrame(s.r)
		if err != nil {
			var ne net.Error
			if errors.As(err, &ne) && ne.Timeout() {
				return errNoResult
			}
			return err
		}
		if f.cmd != cmdWriteResult {
			continue // for example a part of a state
		}
		if len(f.payload) > 0 && len(f.payload)%aes.BlockSize == 0 {
			if p, err := s.decrypt(f.payload); err == nil && writeResultOK(p) {
				return nil
			}
		}
		if writeResultOK(f.payload) {
			return nil
		}
		return errRefused
	}
	return errNoResult
}

func (s *Session) encrypt(plain []byte) ([]byte, error) {
	block, err := aes.NewCipher(s.key)
	if err != nil {
		return nil, err
	}
	p := pad(plain)
	out := make([]byte, len(p))
	cipher.NewCBCEncrypter(block, s.iv).CryptBlocks(out, p)
	return out, nil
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
