//go:build !linux

package main

import "errors"

func openRawFrames(iface, mac string) (frameSource, error) {
	return nil, errors.New("the capture needs Linux")
}

// freeSpace gives -1: the hub does not know the free bytes here.
func freeSpace(dir string) int64 { return -1 }
