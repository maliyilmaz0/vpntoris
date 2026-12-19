package main

import "golang.org/x/sys/windows"

func acquireSingleInstance() (func(), error) {
	n, e := windows.UTF16PtrFromString("Local\\VPNToris-Tray")
	if e != nil {
		return nil, e
	}
	h, e := windows.CreateMutex(nil, false, n)
	if e != nil {
		if h != 0 {
			windows.CloseHandle(h)
		}
		return nil, e
	}
	return func() { windows.CloseHandle(h) }, nil
}
