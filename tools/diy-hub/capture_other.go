//go:build !linux

package main

import "errors"

func openRawFrames(iface, mac string) (frameSource, error) {
	return nil, errors.New("the capture needs Linux")
}
