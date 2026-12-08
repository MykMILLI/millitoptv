// Millitop PC Agent: a small helper that lets the MILLITOP web app turn the
// display off, lock the PC and keep it awake, which a web page cannot do.
//
//	millitop-agent.exe              install (first run) or run (once installed)
//	millitop-agent.exe -run         run in the foreground
//	millitop-agent.exe -uninstall   remove it
package main

import (
	"bufio"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

var defaultOrigins = []string{"https://tvadmin.millitop.net"}

func loadOrigins(dir string) []string {
	origins := append([]string{}, defaultOrigins...)
	file, err := os.Open(filepath.Join(dir, "origins.txt"))
	if err != nil {
		return origins
	}
	defer file.Close()
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if strings.HasPrefix(line, "https://") || strings.HasPrefix(line, "http://localhost") {
			origins = append(origins, line)
		}
	}
	return origins
}

func serve(dir string) error {
	listener, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", agentPort))
	if err != nil {
		return err
	}
	handler := NewServer(newActions(), loadOrigins(dir), agentPort)
	server := &http.Server{
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
	}
	logLine(dir, "listening on 127.0.0.1:%d", agentPort)
	return server.Serve(listener)
}

func logLine(dir, format string, args ...any) {
	path := filepath.Join(dir, "agent.log")
	if info, err := os.Stat(path); err == nil && info.Size() > 256*1024 {
		_ = os.Remove(path)
	}
	file, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return
	}
	defer file.Close()
	fmt.Fprintf(file, "%s %s\n", time.Now().Format("2006-01-02 15:04:05"), fmt.Sprintf(format, args...))
}

func main() {
	run := flag.Bool("run", false, "run the agent in this process")
	uninstall := flag.Bool("uninstall", false, "remove the agent")
	flag.Parse()
	dir := installDir()
	_ = os.MkdirAll(dir, 0o700)
	switch {
	case *uninstall:
		uninstallSelf(dir)
	case *run || runningFromInstallDir(dir):
		if err := serve(dir); err != nil {
			logLine(dir, "stopped: %v", err)
		}
	default:
		installSelf(dir)
	}
}
