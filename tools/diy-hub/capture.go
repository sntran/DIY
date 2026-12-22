package main

// The capture of the packets of a watched device (watch.go). The hub
// reads the frames of the device on the interface of its network, as the
// router sees them, and writes them to files in the pcap format, which
// Wireshark and tcpdump open. A filter of the kernel keeps only the
// frames from and to the MAC address of the device. The files turn: the
// hub keeps captureFiles files of captureFileMax bytes at most.
//
// What the router does not see, the capture does not have: the frames
// that the hardware of the router sends with no help of its processor
// (the acceleration of the network) can be missing, after the first
// packets of a connection.

import (
	"encoding/binary"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

var (
	// The biggest file of a capture, and the most files.
	captureFileMax int64 = 8 << 20
	captureFiles         = 12
	// The longest part of a frame that the capture keeps.
	captureSnap = 4096
)

// CaptureState is the state of a capture for DIY.
type CaptureState struct {
	On      bool   `json:"on"`
	Iface   string `json:"iface,omitempty"`
	Packets int64  `json:"packets"`
	Bytes   int64  `json:"bytes"`
	Last    int64  `json:"last,omitempty"` // the time of the last packet
	Error   string `json:"error,omitempty"`
}

// frameSource gives the frames of an interface. The tests give a fake.
type frameSource interface {
	// Read gives one frame, or (0, nil) when no frame came in a short time.
	Read(buf []byte) (int, error)
	Close() error
}

// openFrames opens the frames of an interface, from and to a MAC
// address (capture_linux.go).
var openFrames = openRawFrames

type capturer struct {
	iface string
	dir   string
	key   string
	src   frameSource
	done  chan struct{}
	ended chan struct{}

	mu    sync.Mutex
	st    CaptureState
	file  *os.File
	size  int64
	index int
}

// startCapture starts a capture, or gives a capturer with the error.
func startCapture(mac, iface, dir, key string) *capturer {
	c := &capturer{iface: iface, dir: dir, key: key, done: make(chan struct{}), ended: make(chan struct{})}
	c.st.Iface = iface
	if iface == "" {
		c.st.Error = "The router has no network for the address of the device."
		close(c.ended)
		return c
	}
	if dir == "" {
		c.st.Error = "The hub has no folder for the capture."
		close(c.ended)
		return c
	}
	src, err := openFrames(iface, mac)
	if err != nil {
		c.st.Error = "The capture did not start: " + err.Error()
		close(c.ended)
		return c
	}
	c.src = src
	c.st.On = true
	c.index = lastCaptureIndex(dir, key)
	go c.loop()
	return c
}

func (c *capturer) state() CaptureState {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.st
}

// stop stops the capture and waits for its end.
func (c *capturer) stop() {
	select {
	case <-c.done:
	default:
		close(c.done)
	}
	<-c.ended
}

func (c *capturer) loop() {
	defer close(c.ended)
	defer c.src.Close()
	defer c.closeFile()
	buf := make([]byte, 65536)
	for {
		select {
		case <-c.done:
			c.mu.Lock()
			c.st.On = false
			c.mu.Unlock()
			return
		default:
		}
		n, err := c.src.Read(buf)
		if err != nil {
			c.mu.Lock()
			c.st.On, c.st.Error = false, "The capture stopped: "+err.Error()
			c.mu.Unlock()
			return
		}
		if n == 0 {
			continue
		}
		if err := c.add(buf[:n], time.Now()); err != nil {
			c.mu.Lock()
			c.st.On, c.st.Error = false, "The capture stopped: "+err.Error()
			c.mu.Unlock()
			return
		}
	}
}

// add writes one frame, and turns the files.
func (c *capturer) add(frame []byte, now time.Time) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.file == nil || c.size >= captureFileMax {
		if err := c.next(); err != nil {
			return err
		}
	}
	kept := frame
	if len(kept) > captureSnap {
		kept = kept[:captureSnap]
	}
	n, err := writeRecord(c.file, now, kept, len(frame))
	if err != nil {
		return err
	}
	c.size += int64(n)
	c.st.Packets++
	c.st.Bytes += int64(len(frame))
	c.st.Last = now.UnixMilli()
	return nil
}

// next closes the file and opens the next one, and removes the oldest
// files (c.mu is locked).
func (c *capturer) next() error {
	if c.file != nil {
		c.file.Close()
	}
	if err := os.MkdirAll(c.dir, 0o700); err != nil {
		return err
	}
	c.index++
	f, err := os.OpenFile(captureName(c.dir, c.key, c.index), os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	n, err := writePcapHeader(f)
	if err != nil {
		f.Close()
		return err
	}
	c.file, c.size = f, int64(n)
	for _, old := range captureList(c.dir, c.key) {
		if old.index <= c.index-captureFiles {
			os.Remove(filepath.Join(c.dir, old.name))
		}
	}
	return nil
}

func (c *capturer) closeFile() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.file != nil {
		c.file.Close()
		c.file = nil
	}
}

func captureName(dir, key string, index int) string {
	return filepath.Join(dir, fmt.Sprintf("capture-%s-%06d.pcap", key, index))
}

type captureFile struct {
	name  string
	index int
}

// captureList gives the files of the capture of a key, oldest first.
func captureList(dir, key string) []captureFile {
	entries, _ := os.ReadDir(dir)
	var out []captureFile
	prefix := "capture-" + key + "-"
	for _, e := range entries {
		name := e.Name()
		if !strings.HasPrefix(name, prefix) || !strings.HasSuffix(name, ".pcap") {
			continue
		}
		var index int
		if _, err := fmt.Sscanf(strings.TrimSuffix(strings.TrimPrefix(name, prefix), ".pcap"), "%d", &index); err == nil {
			out = append(out, captureFile{name, index})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].index < out[j].index })
	return out
}

func lastCaptureIndex(dir, key string) int {
	list := captureList(dir, key)
	if len(list) == 0 {
		return 0
	}
	return list[len(list)-1].index
}

// writePcapHeader writes the header of a pcap file: microseconds,
// Ethernet frames.
func writePcapHeader(w io.Writer) (int, error) {
	h := make([]byte, 24)
	binary.LittleEndian.PutUint32(h[0:], 0xa1b2c3d4)
	binary.LittleEndian.PutUint16(h[4:], 2)
	binary.LittleEndian.PutUint16(h[6:], 4)
	binary.LittleEndian.PutUint32(h[16:], uint32(captureSnap))
	binary.LittleEndian.PutUint32(h[20:], 1) // LINKTYPE_ETHERNET
	return w.Write(h)
}

// writeRecord writes one frame of a pcap file.
func writeRecord(w io.Writer, t time.Time, data []byte, full int) (int, error) {
	h := make([]byte, 16)
	binary.LittleEndian.PutUint32(h[0:], uint32(t.Unix()))
	binary.LittleEndian.PutUint32(h[4:], uint32(t.Nanosecond()/1000))
	binary.LittleEndian.PutUint32(h[8:], uint32(len(data)))
	binary.LittleEndian.PutUint32(h[12:], uint32(full))
	n, err := w.Write(append(h, data...))
	return n, err
}

// macFilter gives the program of the kernel filter that keeps the frames
// from or to a MAC address (6 bytes): the destination is at byte 0, the
// source at byte 6 of an Ethernet frame.
func macFilter(mac []byte) []bpfInstr {
	hi := uint32(mac[0])<<8 | uint32(mac[1])
	lo := binary.BigEndian.Uint32(mac[2:6])
	const (
		ldW   = 0x20 // BPF_LD | BPF_W | BPF_ABS
		ldH   = 0x28 // BPF_LD | BPF_H | BPF_ABS
		jeqK  = 0x15 // BPF_JMP | BPF_JEQ | BPF_K
		retK  = 0x06 // BPF_RET | BPF_K
		keep  = 0x40000
		throw = 0
	)
	return []bpfInstr{
		{ldW, 0, 0, 8},      // 0: the source, bytes 2..5
		{jeqK, 0, 2, lo},    // 1: no -> 4
		{ldH, 0, 0, 6},      // 2: the source, bytes 0..1
		{jeqK, 4, 0, hi},    // 3: yes -> 8
		{ldW, 0, 0, 2},      // 4: the destination, bytes 2..5
		{jeqK, 0, 3, lo},    // 5: no -> 9
		{ldH, 0, 0, 0},      // 6: the destination, bytes 0..1
		{jeqK, 0, 1, hi},    // 7: no -> 9
		{retK, 0, 0, keep},  // 8
		{retK, 0, 0, throw}, // 9
	}
}

// bpfInstr is one instruction of a classic BPF program.
type bpfInstr struct {
	Code   uint16
	Jt, Jf uint8
	K      uint32
}

// runFilter runs a BPF program on a frame, as the kernel does: it gives
// the bytes to keep. The tests check the program with it.
func runFilter(prog []bpfInstr, frame []byte) uint32 {
	var a uint32
	for pc := 0; pc < len(prog); pc++ {
		in := prog[pc]
		switch in.Code {
		case 0x20:
			if int(in.K)+4 > len(frame) {
				return 0
			}
			a = binary.BigEndian.Uint32(frame[in.K:])
		case 0x28:
			if int(in.K)+2 > len(frame) {
				return 0
			}
			a = uint32(binary.BigEndian.Uint16(frame[in.K:]))
		case 0x15:
			if a == in.K {
				pc += int(in.Jt)
			} else {
				pc += int(in.Jf)
			}
		case 0x06:
			return in.K
		}
	}
	return 0
}

// parseMAC gives the 6 bytes of a MAC address.
func parseMAC(mac string) ([]byte, error) {
	k := normMAC(mac)
	if len(k) != 12 {
		return nil, fmt.Errorf("%q is not a MAC address", mac)
	}
	out := make([]byte, 6)
	for i := range out {
		if _, err := fmt.Sscanf(k[2*i:2*i+2], "%02x", &out[i]); err != nil {
			return nil, fmt.Errorf("%q is not a MAC address", mac)
		}
	}
	return out, nil
}
