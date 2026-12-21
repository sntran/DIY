package main

// The pairing code of the hub and the seal of its state, for the relay of
// the app (docs/design.md, "The home hub"; assets/js/hub.js on the page).
//
// The key K is 32 random bytes. The pairing code is "dh1_" and the
// base64url of K. From K, with HKDF-SHA256 and no salt:
//   - the seal key (info "diy-hub seal"): AES-256-GCM;
//   - the write key (info "diy-hub write"), in base64url: the hub sends it
//     to the relay, which checks it with the home;
//   - the home: the first 22 characters of the base64url of the SHA-256 of
//     the write key (as text).
//
// A sealed state: the version (1), a nonce (12 bytes), the ciphertext and
// its tag. The additional data is the home.

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"strings"
)

const codePrefix = "dh1_"

var b64 = base64.RawURLEncoding

// Keys are the keys of a pairing code.
type Keys struct {
	Home  string
	Write string
	aead  cipher.AEAD
}

// NewCode makes a new pairing code.
func NewCode() (string, error) {
	k := make([]byte, 32)
	if _, err := rand.Read(k); err != nil {
		return "", err
	}
	return codePrefix + b64.EncodeToString(k), nil
}

// KeysOf gives the keys of a pairing code.
func KeysOf(code string) (*Keys, error) {
	if !strings.HasPrefix(code, codePrefix) {
		return nil, errors.New("the pairing code does not start with dh1_")
	}
	k, err := b64.DecodeString(code[len(codePrefix):])
	if err != nil || len(k) != 32 {
		return nil, errors.New("the pairing code is not 32 bytes of base64url")
	}
	write, err := hkdf.Key(sha256.New, k, nil, "diy-hub write", 32)
	if err != nil {
		return nil, err
	}
	seal, err := hkdf.Key(sha256.New, k, nil, "diy-hub seal", 32)
	if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(seal)
	if err != nil {
		return nil, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	w := b64.EncodeToString(write)
	sum := sha256.Sum256([]byte(w))
	return &Keys{Home: b64.EncodeToString(sum[:])[:22], Write: w, aead: aead}, nil
}

// Seal seals a state with a random nonce.
func (k *Keys) Seal(plain []byte) ([]byte, error) {
	nonce := make([]byte, 12)
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	return k.sealWith(nonce, plain), nil
}

func (k *Keys) sealWith(nonce, plain []byte) []byte {
	out := append([]byte{1}, nonce...)
	return k.aead.Seal(out, nonce, plain, []byte(k.Home))
}

// The additional data of a command from a page of the app: a sealed
// state of the hub never opens as a command.
func (k *Keys) commandAAD() []byte { return []byte(k.Home + "/command") }

// OpenCommand opens a command that a page of the app sealed (assets/js/
// hub.js, sealCommand): the version (1), a nonce (12 bytes), the
// ciphertext and its tag.
func (k *Keys) OpenCommand(sealed []byte) ([]byte, error) {
	if len(sealed) < 1+12+16 || sealed[0] != 1 {
		return nil, errors.New("a command that is not sealed")
	}
	return k.aead.Open(nil, sealed[1:13], sealed[13:], k.commandAAD())
}

// sealCommand seals a command, as a page does. The tests use it.
func (k *Keys) sealCommand(nonce, plain []byte) []byte {
	out := append([]byte{1}, nonce...)
	return k.aead.Seal(out, nonce, plain, k.commandAAD())
}
