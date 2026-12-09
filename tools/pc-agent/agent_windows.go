//go:build windows

package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

const (
	esContinuous     = 0x80000000
	esSystemRequired = 0x00000001
	runKey           = `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
	runValue         = "MillitopPcAgent"
	exeName          = "millitop-agent.exe"
)

var (
	user32                      = syscall.NewLazyDLL("user32.dll")
	kernel32                    = syscall.NewLazyDLL("kernel32.dll")
	procPostMessageW            = user32.NewProc("PostMessageW")
	procSendMessageTimeoutW     = user32.NewProc("SendMessageTimeoutW")
	procLockWorkStation         = user32.NewProc("LockWorkStation")
	procMessageBoxW             = user32.NewProc("MessageBoxW")
	procSetThreadExecutionState = kernel32.NewProc("SetThreadExecutionState")
)

type powerRequest struct {
	kind  string // "keep", "screenoff"
	on    bool
	reply chan error
}

// windowsActions keeps all power calls on one locked OS thread, because
// SetThreadExecutionState's "stay awake" lasts as long as that thread lives.
type windowsActions struct {
	requests chan powerRequest
	keepOn   bool
}

func newActions() Actions {
	a := &windowsActions{requests: make(chan powerRequest)}
	go a.powerThread()
	return a
}

func (a *windowsActions) powerThread() {
	runtime.LockOSThread()
	keep := false
	for request := range a.requests {
		switch request.kind {
		case "keep":
			keep = request.on
			flags := uintptr(esContinuous)
			if keep {
				flags |= esSystemRequired
			}
			r, _, err := procSetThreadExecutionState.Call(flags)
			if r == 0 {
				request.reply <- fmt.Errorf("Windows refused the keep-awake request: %v", err)
				continue
			}
			request.reply <- nil
		case "screenoff":
			// Drop any "keep the display on" requirement first, then ask for
			// the monitors to power off. System keep-awake is restored after.
			procSetThreadExecutionState.Call(uintptr(esContinuous))
			sent := false
			for i := 0; i < 3; i++ {
				// WM_SYSCOMMAND, SC_MONITORPOWER, 2 = display off. Sent (not just
				// posted) so a busy window cannot swallow it; posted as a backup.
				var result uintptr
				r, _, _ := procSendMessageTimeoutW.Call(0xFFFF, 0x0112, 0xF170, 2, 0x0002, 1000, uintptr(unsafe.Pointer(&result)))
				if r != 0 {
					sent = true
				}
				if p, _, _ := procPostMessageW.Call(0xFFFF, 0x0112, 0xF170, 2); p != 0 {
					sent = true
				}
				time.Sleep(250 * time.Millisecond)
			}
			if keep {
				procSetThreadExecutionState.Call(uintptr(esContinuous | esSystemRequired))
			}
			if !sent {
				request.reply <- fmt.Errorf("Windows did not accept the display-off request")
				continue
			}
			request.reply <- nil
		}
	}
}

func (a *windowsActions) send(kind string, on bool) error {
	reply := make(chan error, 1)
	a.requests <- powerRequest{kind: kind, on: on, reply: reply}
	select {
	case err := <-reply:
		return err
	case <-time.After(5 * time.Second):
		return fmt.Errorf("timed out")
	}
}

func (a *windowsActions) ScreenOff() error { return a.send("screenoff", false) }

func (a *windowsActions) KeepAwake(on bool) error {
	if err := a.send("keep", on); err != nil {
		return err
	}
	a.keepOn = on
	return nil
}

func (a *windowsActions) KeepAwakeOn() bool { return a.keepOn }

func (a *windowsActions) Lock() error {
	r, _, err := procLockWorkStation.Call()
	if r == 0 {
		return fmt.Errorf("Windows did not lock the PC: %v", err)
	}
	return nil
}

func installDir() string {
	base := os.Getenv("LOCALAPPDATA")
	if base == "" {
		base, _ = os.UserCacheDir()
	}
	return filepath.Join(base, "MillitopAgent")
}

func runningFromInstallDir(dir string) bool {
	self, err := os.Executable()
	if err != nil {
		return false
	}
	return strings.EqualFold(filepath.Clean(filepath.Dir(self)), filepath.Clean(dir))
}

func message(text string) {
	title, _ := syscall.UTF16PtrFromString("Millitop PC Agent")
	body, _ := syscall.UTF16PtrFromString(text)
	procMessageBoxW.Call(0, uintptr(unsafe.Pointer(body)), uintptr(unsafe.Pointer(title)), 0x40)
}

func hidden(name string, args ...string) *exec.Cmd {
	cmd := exec.Command(name, args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
	return cmd
}

func copyFile(from, to string) error {
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(to, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o700)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}

func installSelf(dir string) {
	self, err := os.Executable()
	if err != nil {
		message("Could not find the agent program: " + err.Error())
		return
	}
	target := filepath.Join(dir, exeName)
	// Stop an older copy so the file can be replaced. This program has the same
	// file name, so it must exclude itself or it would end its own run and
	// nothing would ever happen on double-click.
	_ = hidden("taskkill", "/IM", exeName, "/F", "/FI", fmt.Sprintf("PID ne %d", os.Getpid())).Run()
	time.Sleep(700 * time.Millisecond)
	if err := copyFile(self, target); err != nil {
		message("Could not install the agent: " + err.Error())
		return
	}
	origins := filepath.Join(dir, "origins.txt")
	if _, err := os.Stat(origins); err != nil {
		_ = os.WriteFile(origins, []byte("# Extra web addresses allowed to control this PC, one per line (https only).\r\n# https://tvadmin.millitop.net is always allowed.\r\n"), 0o600)
	}
	if out, err := hidden("reg", "add", runKey, "/v", runValue, "/t", "REG_SZ", "/d", `"`+target+`"`, "/f").CombinedOutput(); err != nil {
		message("Installed, but could not set it to start with Windows: " + strings.TrimSpace(string(out)))
	}
	start := exec.Command(target, "-run")
	start.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x00000008 | 0x00000200 | 0x08000000}
	if err := start.Start(); err != nil {
		message("Installed, but it could not be started: " + err.Error())
		return
	}
	message("The Millitop PC Agent is installed and running. It starts with Windows.\n\nGo back to the MILLITOP web app: Sleep Mode will now show the agent as connected.")
}

func uninstallSelf(dir string) {
	_ = hidden("reg", "delete", runKey, "/v", runValue, "/f").Run()
	_ = hidden("taskkill", "/IM", exeName, "/F", "/FI", fmt.Sprintf("PID ne %d", os.Getpid())).Run()
	// The running file cannot delete itself; let a short-lived command do it.
	cmd := hidden("cmd", "/c", fmt.Sprintf(`ping -n 3 127.0.0.1 >nul & rmdir /s /q "%s"`, dir))
	_ = cmd.Start()
	message("The Millitop PC Agent was removed.")
}
