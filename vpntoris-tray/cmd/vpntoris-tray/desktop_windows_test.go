package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"vpntoris-tray/internal/trayclient"
)

func TestDesktopRouteValidation(t *testing.T) {
	for _, s := range []string{"", "10.1.2.3", "0.0.0.0/0", "::/0", "10.1.0.0/16,10.1.0.5/16"} {
		if validateRoutes(s) == nil {
			t.Errorf("accepted %q", s)
		}
	}
	if e := validateRoutes("192.0.2.0/24, 198.51.100.1/32"); e != nil {
		t.Fatal(e)
	}
}

type mockVault map[string]string

func (m mockVault) Read(name, field string) (string, error) { return m[name+"/"+field], nil }
func (m mockVault) Write(name, field, value string) error   { m[name+"/"+field] = value; return nil }
func (m mockVault) Delete(name string) error {
	delete(m, name+"/password")
	delete(m, name+"/psk")
	return nil
}

func TestDesktopEdit(t *testing.T) {
	saved := make(chan trayclient.ProfileConfig, 1)
	api := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/profiles" {
			http.NotFound(w, r)
			return
		}
		if r.Method == "GET" {
			json.NewEncoder(w).Encode([]trayclient.Profile{{Name: "office"}, {Name: "in use", Connected: true}})
			return
		}
		var c trayclient.ProfileConfig
		if err := json.NewDecoder(r.Body).Decode(&c); err != nil {
			t.Error(err)
		}
		saved <- c
	}))
	defer api.Close()
	vault := mockVault{"office/password": "example"}
	d := desktop{trayApp: &trayApp{client: &trayclient.Client{BaseURL: api.URL, HTTPClient: api.Client()}, store: vault}}
	cfg := trayclient.ProfileConfig{Name: "office", Host: "example.invalid", Routes: "192.0.2.0/24", Type: "openfortivpn"}
	if _, err := d.handle(request{Action: "save", Config: cfg}); err == nil {
		t.Fatal("accepted duplicate")
	}
	if _, err := d.handle(request{Action: "delete", Name: "in use"}); err == nil {
		t.Fatal("deleted active profile")
	}
	cfg.Name = "renamed"
	if _, err := d.handle(request{Action: "save", Name: "office", Config: cfg}); err != nil {
		t.Fatal(err)
	}
	if (<-saved).Password != "" || vault["renamed/password"] != "example" || vault["office/password"] != "" {
		t.Fatal("unexpected credential migration")
	}
	cfg.Password = "replacement"
	if _, err := d.handle(request{Action: "save", Name: "office", Config: cfg}); err != nil {
		t.Fatal(err)
	}
	if (<-saved).Password != "" || vault["renamed/password"] != "replacement" {
		t.Fatal("password leaked to profile or was not saved")
	}
}
