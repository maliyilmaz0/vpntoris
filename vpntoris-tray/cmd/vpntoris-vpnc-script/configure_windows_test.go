package main

import "testing"

func TestRejectUnexpectedWindowsAdapter(t *testing.T) {
	t.Setenv("TUNIDX", "1")
	t.Setenv("VPNTORIS_IFACE", "VPNToris-profile-test")
	for _, name := range []string{"Ethernet", "VPNToris-other", ""} {
		if err := configureInterface(name, "192.0.2.1", 1412); err == nil {
			t.Fatalf("accepted %q", name)
		}
	}
}
