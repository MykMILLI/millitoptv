//go:build !windows

package main

import (
	"fmt"
	"os"
	"path/filepath"
)

// The agent only does something on Windows; this keeps the tests runnable
// elsewhere.
type unsupportedActions struct{ keep bool }

func newActions() Actions { return &unsupportedActions{} }

func (a *unsupportedActions) ScreenOff() error { return fmt.Errorf("Windows only") }
func (a *unsupportedActions) Lock() error      { return fmt.Errorf("Windows only") }
func (a *unsupportedActions) KeepAwake(on bool) error {
	a.keep = on
	return nil
}
func (a *unsupportedActions) KeepAwakeOn() bool { return a.keep }

func installDir() string {
	dir, _ := os.UserCacheDir()
	return filepath.Join(dir, "MillitopAgent")
}
func runningFromInstallDir(string) bool { return true }
func installSelf(string)                {}
func uninstallSelf(string)              {}
