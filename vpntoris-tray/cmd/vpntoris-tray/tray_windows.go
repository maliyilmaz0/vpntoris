package main

import (
	"encoding/binary"
	webview "github.com/jchv/go-webview2"
	"golang.org/x/sys/windows"
	"unsafe"
)

var user = windows.NewLazySystemDLL("user32.dll")
var controls = windows.NewLazySystemDLL("comctl32.dll")
var notify = windows.NewLazySystemDLL("shell32.dll").NewProc("Shell_NotifyIconW")

// NOTIFYICONDATAW through the Windows 7 balloon icon field.
type notificationIcon struct {
	size               uint32
	hwnd               uintptr
	id, flags, message uint32
	icon               uintptr
	tip                [128]uint16
	state, mask        uint32
	info               [256]uint16
	version            uint32
	title              [64]uint16
	infoFlags          uint32
	guid               windows.GUID
	balloon            uintptr
}
type windowTray struct {
	item  notificationIcon
	added bool
}

func activateExisting() {
	class, _ := windows.UTF16PtrFromString("webview")
	title, _ := windows.UTF16PtrFromString("VPNToris")
	h, _, _ := user.NewProc("FindWindowW").Call(uintptr(unsafe.Pointer(class)), uintptr(unsafe.Pointer(title)))
	if h != 0 {
		showWindow(h)
	}
}
func showWindow(h uintptr) {
	user.NewProc("ShowWindow").Call(h, 9)
	user.NewProc("SetForegroundWindow").Call(h)
}
func (t *windowTray) hide() {
	user.NewProc("ShowWindow").Call(t.item.hwnd, 0)
}
func (t *windowTray) add() {
	ok, _, _ := notify.Call(0, uintptr(unsafe.Pointer(&t.item)))
	t.added = ok != 0
}
func (t *windowTray) remove() {
	notify.Call(2, uintptr(unsafe.Pointer(&t.item)))
	user.NewProc("DestroyIcon").Call(t.item.icon)
}
func attachTray(w webview.WebView) *windowTray {
	h := uintptr(w.Window())
	const trayMsg = 0x8000 + 23
	t := &windowTray{item: notificationIcon{hwnd: h, id: 1, flags: 7, message: trayMsg}}
	t.item.size = uint32(unsafe.Sizeof(t.item))
	tip, _ := windows.UTF16FromString("VPNToris")
	copy(t.item.tip[:], tip)
	// Read a 32px image from the same embedded ICO as the legacy tray.
	for offset := 6; offset+16 <= len(trayIcon) && offset < 6+int(binary.LittleEndian.Uint16(trayIcon[4:]))*16; offset += 16 {
		entry := trayIcon[offset:]
		if entry[0] != 32 {
			continue
		}
		start := binary.LittleEndian.Uint32(entry[12:])
		n := binary.LittleEndian.Uint32(entry[8:])
		if uint64(start)+uint64(n) > uint64(len(trayIcon)) || n == 0 {
			break
		}
		t.item.icon, _, _ = user.NewProc("CreateIconFromResourceEx").Call(uintptr(unsafe.Pointer(&trayIcon[start])), uintptr(n), 1, 0x30000, 32, 32, 0)
		break
	}
	if t.item.icon == 0 {
		return t
	}
	for _, size := range []uintptr{0, 1} {
		user.NewProc("SendMessageW").Call(h, 0x80, size, t.item.icon)
	}
	taskbar, _ := windows.UTF16PtrFromString("TaskbarCreated")
	restart, _, _ := user.NewProc("RegisterWindowMessageW").Call(uintptr(unsafe.Pointer(taskbar)))
	proc := windows.NewCallback(func(hwnd, msg, wp, lp, id, ref uintptr) uintptr {
		switch msg {
		case trayMsg:
			switch lp {
			case 0x202, 0x205: // left/right mouse up
				visible, _, _ := user.NewProc("IsWindowVisible").Call(h)
				minimized, _, _ := user.NewProc("IsIconic").Call(h)
				if visible != 0 && minimized == 0 && lp == 0x202 {
					t.hide()
				} else {
					showWindow(h)
				}
			}
			return 0
		case 0x10: // WM_CLOSE
			if t.added {
				t.hide()
				return 0
			}
		case restart:
			if restart != 0 {
				t.add()
				if !t.added {
					showWindow(h)
				}
			}
		}
		result, _, _ := controls.NewProc("DefSubclassProc").Call(hwnd, msg, wp, lp)
		return result
	})
	if ok, _, _ := controls.NewProc("SetWindowSubclass").Call(h, proc, 1, 0); ok != 0 {
		t.add()
	}
	return t
}

func (t *windowTray) theme(dark bool) {
	var value int32
	if dark {
		value = 1
	}
	// DWMWA_USE_IMMERSIVE_DARK_MODE; ignored by older versions of Windows.
	proc := windows.NewLazySystemDLL("dwmapi.dll").NewProc("DwmSetWindowAttribute")
	if proc.Find() == nil {
		proc.Call(t.item.hwnd, 20, uintptr(unsafe.Pointer(&value)), unsafe.Sizeof(value))
	}
}
