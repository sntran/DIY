package main

import (
	"encoding/hex"
	"strings"
	"testing"
)

// The same values as the tests of the page (test/js/hub.test.js): the key
// 0, 1, …, 31.
const (
	testCode   = "dh1_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
	testHome   = "7-be9IvlVmwEfV37PjADM9"
	testWrite  = "NxH5bhmVlh2weyhh6fI2dODwfPUE79VilLRLptM4syo"
	testSealed = "016465666768696a6b6c6d6e6fbfc0bfb75dbf60c0b23fbb9c2dc21dade5d6415f3bf5ec920e681660e447373d86b3fd69eb55d30d93ec0468d685b3955a15713e240838"
)

func TestKeysMatchThePage(t *testing.T) {
	k, err := KeysOf(testCode)
	if err != nil {
		t.Fatal(err)
	}
	if k.Home != testHome || k.Write != testWrite {
		t.Fatalf("home %s write %s", k.Home, k.Write)
	}
	nonce := []byte{100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111}
	got := hex.EncodeToString(k.sealWith(nonce, []byte(`{"v":1,"t":1797800000000,"stations":[]}`)))
	if got != testSealed {
		t.Fatalf("sealed %s", got)
	}
	s1, _ := k.Seal([]byte("x"))
	s2, _ := k.Seal([]byte("x"))
	if hex.EncodeToString(s1) == hex.EncodeToString(s2) || s1[0] != 1 || len(s1) != 1+12+1+16 {
		t.Fatal("the nonce is not random")
	}
}

func TestCodes(t *testing.T) {
	c, err := NewCode()
	if err != nil || !strings.HasPrefix(c, "dh1_") || len(c) != 47 {
		t.Fatalf("%q %v", c, err)
	}
	if _, err := KeysOf(c); err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"abc", "dh1_!!", "dh1_AAEC"} {
		if _, err := KeysOf(bad); err == nil {
			t.Fatalf("%q gave no error", bad)
		}
	}
}

// A command that the page sealed with the nonce 100, 101, …, 111
// (test/js/hub.test.js): the hub opens it, and a state does not open as a
// command.
const testCommand = "016465666768696a6b6c6d6e6fbfc0aaf803ac76c0aa74efc638d708feb09f024d319efe9712795257c1001f61aaf9ee71ed248c97773a2556fd436c8b7e23073a139fe6a09bcc03d6f4bdf6255c8e4b3318efdcb2ea443483c0260e1e4aab23"

func TestOpenCommand(t *testing.T) {
	k, _ := KeysOf(testCode)
	sealed, _ := hex.DecodeString(testCommand)
	plain, err := k.OpenCommand(sealed)
	if err != nil || string(plain) != `{"cmd":"link","keys":["5037CD3A3B91"],"id":"abc","t":1797800000000}` {
		t.Fatalf("%s %v", plain, err)
	}
	state, _ := k.Seal([]byte(`{"cmd":"link"}`))
	if _, err := k.OpenCommand(state); err == nil {
		t.Fatal("a sealed state opened as a command")
	}
	if _, err := k.OpenCommand([]byte{1, 2}); err == nil {
		t.Fatal("no error")
	}
}
