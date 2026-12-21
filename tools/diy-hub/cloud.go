package main

// The cloud of Pecron (the IoT platform of Quectel), for the setup only.
// The setup signs in one time, and gets for each station its key for the
// local link (authKey) and the names of its fields (its TSL). The calls
// come from pecron-monitor (cloud_api.py and constants.py). The program
// keeps no password and no token: only the keys of the devices.
//
// The setup reads the key of a station with getAuthKey. Some accounts do
// not have that call (the cloud answers 404). For those, the person can
// ask for a new key (regenerateAuthKey) in DIY, one station at a time: a
// new key replaces the old key of the station in the cloud.

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/md5"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Region is a region of the cloud.
type Region struct {
	BaseURL string
	Domains []Domain // the user domains to try, in order
}

// Domain is a user domain of the Pecron app, with its secret. These are
// the values of the app (pecron-monitor, constants.py).
type Domain struct{ Name, Secret string }

// Regions of the cloud.
var Regions = map[string]Region{
	"na": {
		BaseURL: "https://iot-api.landecia.com",
		Domains: []Domain{
			{"C.DM.10351.1", "FA5ZHXSka8y9GHvU91Hz1vWvaDSHE2mGW5B7bpn3fXTW"},
			{"U.DM.10351.1", "HARsQXfeex8vxyaPRAM8fyjqqVuH2uxAGQ3inJ8XxTiB"},
		},
	},
	"eu": {
		BaseURL: "https://iot-api.acceleronix.io",
		Domains: []Domain{{"C.DM.10351.1", "FA5ZHXSka8y9GHvU91Hz1vWvaDSHE2mGW5B7bpn3fXTW"}},
	},
}

// Cloud is a client of the cloud, after the sign-in.
type Cloud struct {
	base  string
	token string
	http  *http.Client
}

// The codes of an answer of the sign-in that tell to try the next domain.
var domainCodes = map[int]bool{5015: true, 5031: true, 5420: true}

type answer struct {
	Code int             `json:"code"`
	Msg  string          `json:"msg"`
	Data json.RawMessage `json:"data"`
	// The HTTP status and the start of the body, for an error that the
	// person can send to the developer.
	status int
	raw    string
}

// detail tells what the cloud answered, with no token and no key: the
// HTTP status and the start of the body.
func (a answer) detail() string {
	raw := a.raw
	if len(raw) > 160 {
		raw = raw[:160] + "…"
	}
	return fmt.Sprintf("HTTP %d: %s", a.status, strings.TrimSpace(raw))
}

// SignIn signs in to the cloud with the email and the password of the
// Pecron account.
func SignIn(region Region, email, password string, client *http.Client) (*Cloud, error) {
	if client == nil {
		client = &http.Client{Timeout: 20 * time.Second}
	}
	c := &Cloud{base: region.BaseURL, http: client}
	var last error
	for _, d := range region.Domains {
		params, err := authParams(email, password, d)
		if err != nil {
			return nil, err
		}
		a, err := c.call("POST", "/v2/enduser/enduserapi/emailPwdLogin", params)
		if err != nil {
			return nil, err
		}
		if a.Code == 200 {
			var data struct {
				AccessToken struct {
					Token string `json:"token"`
				} `json:"accessToken"`
			}
			if err := json.Unmarshal(a.Data, &data); err != nil || data.AccessToken.Token == "" {
				return nil, errors.New("the cloud sent no token")
			}
			c.token = data.AccessToken.Token
			return c, nil
		}
		last = fmt.Errorf("the sign-in failed (code %d): %s", a.Code, a.Msg)
		if !domainCodes[a.Code] {
			break
		}
	}
	return nil, last
}

// authParams makes the fields of the sign-in, as the Pecron app makes
// them: the password is encrypted with AES-CBC, with a key from a random
// text, and the fields are signed with the secret of the domain.
func authParams(email, password string, d Domain) (url.Values, error) {
	random, err := randomText(16)
	if err != nil {
		return nil, err
	}
	sum := md5.Sum([]byte(random))
	m := strings.ToUpper(hex.EncodeToString(sum[:]))
	key := m[8:24]
	iv := key[8:16] + key[0:8]
	block, err := aes.NewCipher([]byte(key))
	if err != nil {
		return nil, err
	}
	plain := pad([]byte(password))
	enc := make([]byte, len(plain))
	cipher.NewCBCEncrypter(block, []byte(iv)).CryptBlocks(enc, plain)
	pwd := base64.StdEncoding.EncodeToString(enc)
	sig := sha256.Sum256([]byte(email + pwd + random + d.Secret))
	return url.Values{
		"email":      {email},
		"pwd":        {pwd},
		"random":     {random},
		"userDomain": {d.Name},
		"signature":  {hex.EncodeToString(sig[:])},
	}, nil
}

func pad(b []byte) []byte {
	n := aes.BlockSize - len(b)%aes.BlockSize
	return append(append([]byte{}, b...), bytes.Repeat([]byte{byte(n)}, n)...)
}

const letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

func randomText(n int) (string, error) {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	for i := range b {
		b[i] = letters[int(b[i])%len(letters)]
	}
	return string(b), nil
}

func (c *Cloud) call(method, path string, form url.Values) (answer, error) {
	var body io.Reader
	u := c.base + path
	if method == "POST" {
		body = strings.NewReader(form.Encode())
	} else if form != nil {
		u += "?" + form.Encode()
	}
	req, err := http.NewRequest(method, u, body)
	if err != nil {
		return answer{}, err
	}
	if method == "POST" {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	if c.token != "" {
		req.Header.Set("Authorization", c.token)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return answer{}, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return answer{}, err
	}
	var a answer
	if err := json.Unmarshal(data, &a); err != nil {
		return answer{}, fmt.Errorf("the cloud sent an answer that is not JSON (HTTP %d)", resp.StatusCode)
	}
	a.status, a.raw = resp.StatusCode, string(data)
	return a, nil
}

// CloudDevice is a station of the account.
type CloudDevice struct {
	ProductKey string
	DeviceKey  string
	Name       string
	Product    string
}

// Devices gives the stations of the account.
func (c *Cloud) Devices() ([]CloudDevice, error) {
	var out []CloudDevice
	seen := map[string]bool{}
	for page := 1; page <= 20; page++ {
		a, err := c.call("GET", "/v2/binding/enduserapi/userDeviceList",
			url.Values{"pageNum": {fmt.Sprint(page)}, "pageSize": {"100"}})
		if err != nil {
			return nil, err
		}
		if a.Code != 200 {
			return nil, fmt.Errorf("the list of devices failed (code %d): %s", a.Code, a.Msg)
		}
		var data struct {
			List []struct {
				ProductKey  string `json:"productKey"`
				DeviceKey   string `json:"deviceKey"`
				DeviceName  string `json:"deviceName"`
				ProductName string `json:"productName"`
			} `json:"list"`
			Total int `json:"total"`
		}
		if err := json.Unmarshal(a.Data, &data); err != nil {
			return nil, errors.New("the list of devices is not in the known form")
		}
		for _, d := range data.List {
			if d.ProductKey == "" || d.DeviceKey == "" || seen[d.DeviceKey] {
				continue
			}
			seen[d.DeviceKey] = true
			name := d.DeviceName
			if name == "" {
				name = d.ProductName
			}
			out = append(out, CloudDevice{d.ProductKey, d.DeviceKey, name, d.ProductName})
		}
		if len(data.List) < 100 || (data.Total > 0 && len(out) >= data.Total) {
			break
		}
	}
	return out, nil
}

// AuthKey gives the key of the local link of a station. It uses only
// getAuthKey, which reads the key.
func (c *Cloud) AuthKey(pk, dk string) (string, error) {
	return c.authKey("getAuthKey", pk, dk)
}

// NewAuthKey makes a new key of the local link of a station
// (regenerateAuthKey), and gives it. The old key of the station stops.
// The hub calls it only on a command of the person (command.go).
func (c *Cloud) NewAuthKey(pk, dk string) (string, error) {
	return c.authKey("regenerateAuthKey", pk, dk)
}

func (c *Cloud) authKey(call, pk, dk string) (string, error) {
	a, err := c.call("POST", "/v2/binding/enduserapi/"+call, url.Values{"pk": {pk}, "dk": {dk}})
	if err != nil {
		return "", err
	}
	// Some answers have the key with no code of 200: the key decides.
	var data struct {
		AuthKey string `json:"authKey"`
	}
	if json.Unmarshal(a.Data, &data) == nil && data.AuthKey != "" {
		return data.AuthKey, nil
	}
	return "", fmt.Errorf("the cloud gave no key (%s)", a.detail())
}

// Names gives the names of the fields of a product, from its data model
// (TSL).
func (c *Cloud) Names(pk string) (*Names, error) {
	a, err := c.call("GET", "/v2/binding/enduserapi/productTSL", url.Values{"pk": {pk}})
	if err != nil {
		return nil, err
	}
	if a.Code != 200 {
		return nil, fmt.Errorf("the data model failed (code %d): %s", a.Code, a.Msg)
	}
	return namesFromTSL(a.Data)
}

// namesFromTSL reads the names of the data model. A struct can give the
// names of its parts in its specs, as a list of {id, code}.
func namesFromTSL(raw json.RawMessage) (*Names, error) {
	var tsl struct {
		Properties []struct {
			ID    int             `json:"id"`
			Code  string          `json:"code"`
			Specs json.RawMessage `json:"specs"`
		} `json:"properties"`
	}
	if err := json.Unmarshal(raw, &tsl); err != nil {
		return nil, errors.New("the data model is not in the known form")
	}
	n := &Names{Top: map[int]string{}, Parts: map[string]map[int]string{}}
	for _, p := range tsl.Properties {
		if p.Code == "" {
			continue
		}
		n.Top[p.ID] = p.Code
		var parts []struct {
			ID   int    `json:"id"`
			Code string `json:"code"`
		}
		if json.Unmarshal(p.Specs, &parts) == nil {
			for _, part := range parts {
				if part.Code == "" || part.ID == 0 {
					continue
				}
				if n.Parts[p.Code] == nil {
					n.Parts[p.Code] = map[int]string{}
				}
				n.Parts[p.Code][part.ID] = part.Code
			}
		}
	}
	return n, nil
}
