package main

import (
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

func configureInterface(name, address string, mtu int) error {
	idx, err := strconv.Atoi(os.Getenv("TUNIDX"))
	if err != nil || idx <= 0 || !strings.HasPrefix(name, "VPNToris-") || name != os.Getenv("VPNTORIS_IFACE") {
		return fmt.Errorf("invalid tunnel identifier")
	}
	nic, err := net.InterfaceByIndex(idx)
	if err != nil || nic.Name != name {
		return fmt.Errorf("tunnel adapter mismatch")
	}
	tool := filepath.Join(os.Getenv("SystemRoot"), "System32", "netsh.exe")
	for _, args := range [][]string{
		{"interface", "ipv4", "set", "subinterface", strconv.Itoa(idx), "mtu=" + strconv.Itoa(mtu), "store=active"},
		{"interface", "ipv4", "set", "address", "name=" + strconv.Itoa(idx), "source=static", "address=" + address, "mask=255.255.255.255", "gateway=none", "store=active"},
	} {
		if out, e := exec.Command(tool, args...).CombinedOutput(); e != nil {
			return fmt.Errorf("adapter setup: %w: %s", e, out)
		}
	}
	return os.WriteFile(os.Getenv("VPNTORIS_READY"), []byte("VPNTORIS_INTERFACE="+name+"\n"), 0600)
}
