//go:build windows

package main

import (
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"sync"
	"syscall"
	"time"
)

var controllerMu sync.Mutex
var controller *exec.Cmd

func ensureDaemonRunning() {
	controllerMu.Lock()
	defer controllerMu.Unlock()
	if controller != nil {
		return
	}
	if c, e := net.DialTimeout("tcp", "127.0.0.1:17984", time.Second); e == nil {
		c.Close()
		return
	}
	exe, e := os.Executable()
	if e != nil {
		return
	}
	c := exec.Command(filepath.Join(filepath.Dir(exe), "vpntorisd.exe"), "--daemon", strconv.Itoa(os.Getpid()))
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if c.Start() != nil {
		return
	}
	controller = c
	go func() { _ = c.Wait(); controllerMu.Lock(); controller = nil; controllerMu.Unlock() }()
}
