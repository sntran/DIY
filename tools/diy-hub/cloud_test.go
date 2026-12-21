package main

import (
	"bufio"
	"crypto/aes"
	"crypto/cipher"
	"crypto/md5"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

// A fake cloud: the first domain does not know the email, the second
// does.
type fakeCloud struct {
	mu        sync.Mutex
	paths     []string
	noDevices bool
	noNewKey  bool // regenerateAuthKey refuses
	noKeys    bool // the cloud has no getAuthKey (404)
}

func (c *fakeCloud) handler(t *testing.T) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c.mu.Lock()
		c.paths = append(c.paths, r.URL.Path)
		c.mu.Unlock()
		reply := func(code int, data any) {
			raw, _ := json.Marshal(data)
			fmt.Fprintf(w, `{"code":%d,"msg":"m","data":%s}`, code, raw)
		}
		if r.URL.Path != "/v2/enduser/enduserapi/emailPwdLogin" && r.Header.Get("Authorization") != "tok" {
			reply(401, nil)
			return
		}
		switch r.URL.Path {
		case "/v2/enduser/enduserapi/emailPwdLogin":
			r.ParseForm()
			if r.Form.Get("userDomain") == "D1" {
				reply(5031, nil)
				return
			}
			// Check the password and the signature, as the cloud does.
			random := r.Form.Get("random")
			sum := md5.Sum([]byte(random))
			m := strings.ToUpper(hex.EncodeToString(sum[:]))
			key, iv := m[8:24], m[8:24][8:16]+m[8:24][0:8]
			enc, _ := base64.StdEncoding.DecodeString(r.Form.Get("pwd"))
			block, _ := aes.NewCipher([]byte(key))
			plain := make([]byte, len(enc))
			cipher.NewCBCDecrypter(block, []byte(iv)).CryptBlocks(plain, enc)
			plain, _ = unpad(plain)
			sig := sha256.Sum256([]byte(r.Form.Get("email") + r.Form.Get("pwd") + random + "S2"))
			if string(plain) != "secret" || r.Form.Get("signature") != hex.EncodeToString(sig[:]) {
				reply(5000, nil)
				return
			}
			reply(200, map[string]any{"accessToken": map[string]string{"token": "tok"}})
		case "/v2/binding/enduserapi/userDeviceList":
			if c.noDevices {
				reply(200, map[string]any{"total": 0, "list": []map[string]string{}})
				return
			}
			reply(200, map[string]any{"total": 3, "list": []map[string]string{
				{"productKey": "p11vwW", "deviceKey": "5037CD3A3B91", "deviceName": "Home F5000", "productName": "F5000LFP"},
				{"productKey": "p11wV4", "deviceKey": "AABBCCDDEE01", "productName": "E3600LFP"},
				{"productKey": "p11wV4", "deviceKey": "AABBCCDDEE02", "productName": "E3600LFP"},
			}})
		case "/v2/binding/enduserapi/getAuthKey":
			if c.noKeys {
				http.NotFound(w, r)
				return
			}
			r.ParseForm()
			if r.Form.Get("dk") == "AABBCCDDEE02" {
				reply(4007, nil)
				return
			}
			reply(200, map[string]string{"authKey": "MDEyMzQ1Njc4OWFiY2RlZg=="})
		case "/v2/binding/enduserapi/regenerateAuthKey":
			if c.noNewKey {
				reply(5000, nil)
				return
			}
			r.ParseForm()
			reply(200, map[string]string{"authKey": "bmV3a2V5LSIgKyBkaw==" + r.Form.Get("dk")})
		case "/v2/binding/enduserapi/productTSL":
			if r.URL.Query().Get("pk") == "p11wV4" {
				reply(500, nil)
				return
			}
			reply(200, map[string]any{"properties": []map[string]any{{"id": 1, "code": "battery_percentage"}}})
		default:
			http.NotFound(w, r)
		}
	})
}

func TestSetup(t *testing.T) {
	fc := &fakeCloud{}
	srv := httptest.NewServer(fc.handler(t))
	defer srv.Close()
	region := Region{BaseURL: srv.URL, Domains: []Domain{{"D1", "S1"}, {"D2", "S2"}}}
	path := filepath.Join(t.TempDir(), "diy-hub.json")
	os.WriteFile(path, []byte(`{"listen":":9000","devices":[{"name":"x","device_key":"5037CD3A3B91","auth_key":"a","ip":"192.168.8.61"}]}`), 0o644)
	var out strings.Builder
	in := bufio.NewReader(strings.NewReader("me@example.com\nsecret\n"))
	if err := setup(in, &out, path, region, srv.Client()); err != nil {
		t.Fatalf("%v\n%s", err, out.String())
	}
	cfg, err := loadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Devices) != 2 || cfg.Listen != ":9000" || cfg.Devices[0].IP != "192.168.8.61" || cfg.Devices[0].Names.Top[1] != "battery_percentage" || cfg.Devices[1].Names != nil {
		t.Fatalf("config: %+v", cfg)
	}
	if !strings.HasPrefix(cfg.Code, "dh1_") || cfg.site() != DefaultSite {
		t.Fatalf("no pairing code: %+v", cfg)
	}
	if info, _ := os.Stat(path); info.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v", info.Mode().Perm())
	}
	data, _ := os.ReadFile(path)
	if strings.Contains(string(data), "secret") || strings.Contains(string(data), "tok") {
		t.Fatal("the config has the password or the token")
	}
	for _, p := range fc.paths {
		if strings.Contains(p, "regenerate") || strings.Contains(p, "Control") {
			t.Fatalf("the setup called %s", p)
		}
	}
	if !strings.Contains(out.String(), "no key") {
		t.Fatalf("output: %s", out.String())
	}
}

func TestSignInErrors(t *testing.T) {
	fc := &fakeCloud{}
	srv := httptest.NewServer(fc.handler(t))
	defer srv.Close()
	// Only the domain that does not know the email.
	if _, err := SignIn(Region{BaseURL: srv.URL, Domains: []Domain{{"D1", "S1"}}}, "me", "secret", srv.Client()); err == nil {
		t.Fatal("no error")
	}
	// A wrong password stops at the first domain that knows the email.
	if _, err := SignIn(Region{BaseURL: srv.URL, Domains: []Domain{{"D2", "S2"}}}, "me", "wrong", srv.Client()); err == nil {
		t.Fatal("no error")
	}
	bad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("<html>")) }))
	defer bad.Close()
	if _, err := SignIn(Region{BaseURL: bad.URL, Domains: []Domain{{"D2", "S2"}}}, "me", "secret", bad.Client()); err == nil {
		t.Fatal("no error")
	}
}

// The answer of the cloud to a key: the key decides, and an error tells
// the HTTP status and the start of the body.
func TestAuthKeyAnswers(t *testing.T) {
	var status int
	var body string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(status)
		fmt.Fprint(w, body)
	}))
	defer srv.Close()
	c := &Cloud{base: srv.URL, token: "tok", http: srv.Client()}

	status, body = 200, `{"data":{"authKey":"a2V5"}}`
	if key, err := c.AuthKey("p", "d"); err != nil || key != "a2V5" {
		t.Fatalf("%q %v", key, err)
	}
	status, body = 404, `{"timestamp":1,"status":404,"error":"Not Found","path":"/v2/binding/enduserapi/getAuthKey"}`
	if _, err := c.AuthKey("p", "d"); err == nil || !strings.Contains(err.Error(), "HTTP 404") || !strings.Contains(err.Error(), "Not Found") {
		t.Fatalf("%v", err)
	}
	status, body = 200, `{"code":5000,"msg":"`+strings.Repeat("x", 300)+`"}`
	if _, err := c.AuthKey("p", "d"); err == nil || !strings.Contains(err.Error(), "…") {
		t.Fatalf("%v", err)
	}
}
