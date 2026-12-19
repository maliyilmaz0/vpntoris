package main

import (
	"crypto/rand"
	_ "embed"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"

	webview "github.com/jchv/go-webview2"
	"vpntoris-tray/internal/helperipc"
	"vpntoris-tray/internal/trayclient"
)

//go:embed desktop.html
var page string

//go:embed desktop.css
var sheet string

//go:embed desktop.js
var script string

type desktop struct {
	*trayApp
	edits sync.Mutex
}
type request struct {
	Action, Name, Value string
	Remember            bool
	Config              trayclient.ProfileConfig
}

func main() {
	runtime.LockOSThread()
	release, err := acquireSingleInstance()
	if err != nil {
		activateExisting()
		return
	}
	defer release()
	ensureDaemonRunning()
	app := &desktop{trayApp: newTrayApp()}
	app.client.HTTPClient.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	w := webview.NewWithOptions(webview.WebViewOptions{
		AutoFocus: true, DataPath: filepath.Join(os.Getenv("LOCALAPPDATA"), "VPNToris", "WebView"),
		WindowOptions: webview.WindowOptions{Title: "VPNToris", Width: 426, Height: 639, Center: true},
	})
	if w == nil {
		showTextDialog("VPNToris", "Microsoft Edge WebView2 Runtime is required.")
		return
	}
	defer w.Destroy()
	w.SetSize(410, 600, webview.HintNone)
	w.SetSize(370, 460, webview.HintMin)
	tray := attachTray(w)
	defer tray.remove()
	if len(os.Args) > 1 && os.Args[1] == "--background" && tray.added {
		tray.hide()
	}
	// Bind only the embedded page. Never expose the capability to later navigations.
	key := rand.Text()
	err = w.Bind("sendRequest", func(token string, id uint32, r request) {
		if token != key {
			return
		}
		if r.Action == "theme" {
			tray.theme(r.Value == "dark")
			return
		}
		if r.Action == "quit" {
			w.Terminate()
			return
		}
		go func() {
			data, e := app.handle(r)
			var message string
			if e != nil {
				message = e.Error()
			}
			payload, _ := json.Marshal([]any{id, data, message})
			w.Dispatch(func() { w.Eval("window.reply_" + key + "?.(..." + string(payload) + ")") })
		}()
	})
	if err != nil {
		return
	}
	content := strings.NewReplacer("__KEY__", key, "__CSS__", sheet, "__SCRIPT__", script, "__ICON__", base64.StdEncoding.EncodeToString(trayIcon)).Replace(page)
	w.SetHtml(content)
	w.Run()
}

func (d *desktop) handle(r request) (any, error) {
	c := d.client
	switch r.Action {
	case "preferences":
		root, err := os.UserConfigDir()
		if err != nil {
			return nil, err
		}
		path := filepath.Join(root, "VPNToris", "display.json")
		if r.Value == "" {
			data, e := os.ReadFile(path)
			if os.IsNotExist(e) {
				return nil, nil
			}
			if e != nil || !json.Valid(data) {
				return nil, errors.New("Invalid display preferences")
			}
			return json.RawMessage(data), nil
		}
		var prefs struct {
			Language, Theme string
			Traffic         bool
		}
		if json.Unmarshal([]byte(r.Value), &prefs) != nil || (prefs.Language != "tr" && prefs.Language != "en") || (prefs.Theme != "light" && prefs.Theme != "dark" && prefs.Theme != "system") {
			return nil, errors.New("Invalid preferences")
		}
		return nil, os.WriteFile(path, []byte(r.Value), 0600)
	case "snapshot":
		profiles, err := c.Profiles()
		if err != nil {
			ensureDaemonRunning()
			return nil, errors.New("Controller offline")
		}
		traffic, _ := d.read("traffic")
		return map[string]any{"profiles": profiles, "ready": helperipc.Ready(), "traffic": traffic}, nil
	case "config":
		return c.ProfileConfig(r.Name)
	case "logs":
		logs, e := c.Logs(r.Name)
		if e != nil && strings.Contains(e.Error(), "cannot find the file") {
			return "", nil
		}
		return logs, e
	case "routes", "history", "analytics", "flows":
		return d.read(r.Action)
	case "test":
		if net.ParseIP(r.Value).To4() == nil {
			return nil, errors.New("Invalid IPv4 address")
		}
		return d.read("route-check?target=" + url.QueryEscape(r.Value))
	case "password":
		secret, _ := d.store.Read(r.Name, "password")
		return secret != "", nil
	case "connect":
		cfg, e := c.ProfileConfig(r.Name)
		if e != nil {
			return nil, e
		}
		if cfg.Type == "ipsec" || cfg.ExternalBrowser {
			return nil, errors.New("Unsupported authentication on Windows")
		}
		pw := r.Value
		if pw == "" {
			pw, _ = d.store.Read(r.Name, "password")
		}
		if pw == "" && cfg.User != "" {
			return nil, errors.New("Password required")
		}
		if e = c.Connect(r.Name, pw, ""); e != nil {
			return nil, e
		}
		if r.Remember && r.Value != "" {
			return nil, d.store.Write(r.Name, "password", pw)
		}
		return nil, nil
	case "otp":
		return nil, c.SubmitOTP(r.Name, r.Value)
	case "disconnect":
		return nil, c.Disconnect(r.Name)
	case "reset":
		return nil, c.ResetAll()
	case "save", "delete":
		d.edits.Lock()
		defer d.edits.Unlock()
		profiles, e := c.Profiles()
		if e != nil {
			return nil, e
		}
		cfg := r.Config
		cfg.Name = strings.TrimSpace(cfg.Name)
		cfg.Host = strings.TrimSpace(cfg.Host)
		found := false
		for _, p := range profiles {
			if p.Name == r.Name {
				found = true
				if p.Connected || p.NeedsOTP {
					return nil, errors.New("Disconnect first")
				}
			}
			if r.Action == "save" && p.Name != r.Name && strings.EqualFold(p.Name, cfg.Name) {
				return nil, errors.New("Profile name already in use")
			}
		}
		if r.Name != "" && !found {
			return nil, errors.New("Profile no longer exists")
		}
		if r.Action == "delete" {
			if !found {
				return nil, errors.New("Select a profile")
			}
			if e = c.DeleteProfile(r.Name); e != nil {
				return nil, e
			}
			return nil, d.store.Delete(r.Name)
		}
		if cfg.Name == "" || cfg.Host == "" {
			return nil, errors.New("Name and host are required")
		}
		if (cfg.Type == "ipsec" && r.Name == "") || cfg.ExternalBrowser {
			return nil, errors.New("Unsupported authentication on Windows")
		}
		if e = validateRoutes(cfg.Routes); e != nil {
			return nil, e
		}
		pw := cfg.Password
		cfg.Password = ""
		if cfg.IPSec != nil {
			cfg.IPSec.PreSharedKey = ""
		}
		if e = c.SaveProfile(cfg, r.Name); e != nil {
			return nil, e
		}
		rename := r.Name != "" && r.Name != cfg.Name
		if pw == "" && rename {
			pw, _ = d.store.Read(r.Name, "password")
		}
		if pw != "" {
			if e = d.store.Write(cfg.Name, "password", pw); e != nil {
				return nil, e
			}
		}
		if rename && !strings.EqualFold(r.Name, cfg.Name) {
			if secret, _ := d.store.Read(r.Name, "psk"); secret != "" {
				if e = d.store.Write(cfg.Name, "psk", secret); e != nil {
					return nil, e
				}
			}
			return nil, d.store.Delete(r.Name)
		}
		return nil, nil
	}
	return nil, errors.New("Unknown command")
}

func validateRoutes(value string) error {
	routes := strings.FieldsFunc(value, func(c rune) bool { return c == ',' || c == ';' || c == '\n' })
	if len(routes) == 0 || len(routes) > 64 {
		return errors.New("Enter 1–64 IPv4 routes")
	}
	seen := map[string]bool{}
	for _, s := range routes {
		ip, n, e := net.ParseCIDR(strings.TrimSpace(s))
		if e != nil || ip.To4() == nil || n.String() == "0.0.0.0/0" || seen[n.String()] {
			return fmt.Errorf("Invalid or duplicate route: %s", s)
		}
		seen[n.String()] = true
	}
	return nil
}

func (d *desktop) read(endpoint string) (json.RawMessage, error) {
	client := *d.client.HTTPClient
	client.Timeout = 5 * time.Second
	res, e := client.Get(d.client.BaseURL + "/api/" + endpoint)
	if e != nil {
		return nil, e
	}
	defer res.Body.Close()
	data, e := io.ReadAll(io.LimitReader(res.Body, 8<<20))
	if e != nil {
		return nil, e
	}
	if res.StatusCode != 200 || !json.Valid(data) {
		return nil, errors.New("Controller returned invalid data")
	}
	return data, nil
}
