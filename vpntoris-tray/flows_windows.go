package main

import (
	"encoding/binary"
	"fmt"
	"golang.org/x/sys/windows"
	"net"
	"path/filepath"
	"strconv"
	"unsafe"
)

func init() { platformFlows = windowsFlows }

// Attribute established IPv4 TCP flows to the tunnel that owns the local address.
func windowsFlows() ([]activeFlow, error) {
	profiles, e := loadConfigs()
	if e != nil {
		return nil, e
	}
	owners := map[string]string{}
	for _, p := range profiles {
		name := nativeFortiInterface(p.Name)
		if name == "" {
			continue
		}
		nic, e := net.InterfaceByName(name)
		if e != nil {
			continue
		}
		addrs, _ := nic.Addrs()
		for _, a := range addrs {
			if ip, _, err := net.ParseCIDR(a.String()); err == nil {
				owners[ip.String()] = p.Name
			}
		}
	}
	out := []activeFlow{}
	if len(owners) == 0 {
		return out, nil
	}
	table := windows.NewLazySystemDLL("iphlpapi.dll").NewProc("GetExtendedTcpTable")
	var size uint32
	var buf []byte
	for attempt := 0; attempt < 4; attempt++ {
		var ptr *byte
		if len(buf) > 0 {
			ptr = &buf[0]
		}
		rc, _, _ := table.Call(uintptr(unsafe.Pointer(ptr)), uintptr(unsafe.Pointer(&size)), 0, windows.AF_INET, 5, 0)
		if rc == 0 {
			break
		}
		if rc != uintptr(windows.ERROR_INSUFFICIENT_BUFFER) || attempt == 3 {
			return nil, fmt.Errorf("TCP table: %d", rc)
		}
		buf = make([]byte, size)
	}
	if len(buf) < 4 {
		return out, nil
	}
	count := binary.LittleEndian.Uint32(buf)
	buf = buf[4:]
	for ; count > 0 && len(buf) >= 24; count-- {
		row := buf[:24]
		buf = buf[24:]
		if binary.LittleEndian.Uint32(row) != 5 {
			continue
		}
		local := net.IP(row[4:8]).String()
		profile, ok := owners[local]
		if !ok {
			continue
		}
		pid := binary.LittleEndian.Uint32(row[20:])
		ip := net.IP(row[12:16]).String()
		port := int(binary.BigEndian.Uint16(row[16:]))
		process := "PID " + strconv.Itoa(int(pid))
		if h, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid); err == nil {
			var path [1024]uint16
			n := uint32(len(path))
			if windows.QueryFullProcessImageName(h, 0, &path[0], &n) == nil {
				process = filepath.Base(windows.UTF16ToString(path[:n]))
			}
			windows.CloseHandle(h)
		}
		src := net.JoinHostPort(local, strconv.Itoa(int(binary.BigEndian.Uint16(row[8:]))))
		dst := net.JoinHostPort(ip, strconv.Itoa(port))
		out = append(out, activeFlow{ID: src + "-" + dst, Profile: profile, Process: process, PID: int(pid), Local: src, Remote: dst, RemoteIP: ip, Port: port, Protocol: "TCP"})
	}
	return out, nil
}
