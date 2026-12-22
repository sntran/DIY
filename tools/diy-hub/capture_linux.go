//go:build linux

package main

// The frames of an interface on Linux: a packet socket (AF_PACKET) on the
// interface, with a kernel filter on the MAC address. It needs the right
// of root, which the service of the hub has on the router.

import (
	"errors"
	"net"
	"syscall"
	"unsafe"
)

type rawFrames struct{ fd int }

func htons(v uint16) uint16 { return v<<8 | v>>8 }

func openRawFrames(iface, mac string) (frameSource, error) {
	addr, err := parseMAC(mac)
	if err != nil {
		return nil, err
	}
	ifi, err := net.InterfaceByName(iface)
	if err != nil {
		return nil, err
	}
	fd, err := syscall.Socket(syscall.AF_PACKET, syscall.SOCK_RAW, int(htons(syscall.ETH_P_ALL)))
	if err != nil {
		return nil, err
	}
	prog := macFilter(addr)
	filter := make([]syscall.SockFilter, len(prog))
	for i, in := range prog {
		filter[i] = syscall.SockFilter{Code: in.Code, Jt: in.Jt, Jf: in.Jf, K: in.K}
	}
	fprog := syscall.SockFprog{Len: uint16(len(filter)), Filter: &filter[0]}
	if _, _, e := syscall.Syscall6(syscall.SYS_SETSOCKOPT, uintptr(fd), syscall.SOL_SOCKET,
		syscall.SO_ATTACH_FILTER, uintptr(unsafe.Pointer(&fprog)), unsafe.Sizeof(fprog), 0); e != 0 {
		syscall.Close(fd)
		return nil, e
	}
	if err := syscall.Bind(fd, &syscall.SockaddrLinklayer{Protocol: htons(syscall.ETH_P_ALL), Ifindex: ifi.Index}); err != nil {
		syscall.Close(fd)
		return nil, err
	}
	tv := syscall.Timeval{Sec: 1}
	if err := syscall.SetsockoptTimeval(fd, syscall.SOL_SOCKET, syscall.SO_RCVTIMEO, &tv); err != nil {
		syscall.Close(fd)
		return nil, err
	}
	return &rawFrames{fd: fd}, nil
}

func (r *rawFrames) Read(buf []byte) (int, error) {
	n, _, err := syscall.Recvfrom(r.fd, buf, 0)
	if err != nil {
		if errors.Is(err, syscall.EAGAIN) || errors.Is(err, syscall.EINTR) {
			return 0, nil
		}
		return 0, err
	}
	return n, nil
}

func (r *rawFrames) Close() error { return syscall.Close(r.fd) }

// freeSpace gives the free bytes of the storage of a folder, or -1.
func freeSpace(dir string) int64 {
	var st syscall.Statfs_t
	if err := syscall.Statfs(dir, &st); err != nil {
		return -1
	}
	return int64(st.Bavail) * int64(st.Bsize)
}
