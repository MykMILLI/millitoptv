package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

const (
	agentVersion = "1.0.0"
	agentPort    = 47831
	maxDelaySecs = 3600
)

// Actions is what the agent can do to the computer. Only these four things
// are reachable from the web app.
type Actions interface {
	ScreenOff() error
	Lock() error
	KeepAwake(on bool) error
	KeepAwakeOn() bool
}

// Server answers the MILLITOP web app on 127.0.0.1. Every request must come
// from an allowed web origin (a browser always sends its page's origin and a
// website cannot change it), be addressed to this machine by its loopback
// name (blocks DNS rebinding), and, for anything that acts, carry a custom
// header so the browser has to ask permission first.
type Server struct {
	actions Actions
	origins map[string]bool
	port    int

	mu      sync.Mutex
	pending *time.Timer
}

func NewServer(actions Actions, origins []string, port int) *Server {
	set := map[string]bool{}
	for _, origin := range origins {
		origin = strings.TrimRight(strings.TrimSpace(origin), "/")
		if origin != "" {
			set[origin] = true
		}
	}
	return &Server{actions: actions, origins: set, port: port}
}

// originAllowed accepts the listed web addresses and any https address under
// millitop.net (the web app, the dashboard and its siblings).
func (s *Server) originAllowed(origin string) bool {
	if s.origins[origin] {
		return true
	}
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" || u.Port() != "" || (u.Path != "" && u.Path != "/") {
		return false
	}
	host := strings.ToLower(u.Hostname())
	return host == "millitop.net" || strings.HasSuffix(host, ".millitop.net")
}

func (s *Server) hostAllowed(host string) bool {
	host = strings.ToLower(host)
	return host == "127.0.0.1:"+itoa(s.port) || host == "localhost:"+itoa(s.port)
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [12]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	return string(b[i:])
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if !s.hostAllowed(r.Host) {
		writeJSON(w, http.StatusForbidden, map[string]any{"ok": false, "error": "wrong host"})
		return
	}
	origin := r.Header.Get("Origin")
	if origin == "" {
		// Not a web page (for example a person checking with a tool).
		if r.Method == http.MethodGet && r.URL.Path == "/health" {
			writeJSON(w, http.StatusOK, map[string]any{"ok": true, "agent": "millitop-pc-agent", "version": agentVersion})
			return
		}
		writeJSON(w, http.StatusForbidden, map[string]any{"ok": false, "error": "origin required"})
		return
	}
	if !s.originAllowed(origin) {
		// Nothing is done for this page, but it is told why, so the web app
		// can say "add this address to origins.txt" instead of a vague
		// "could not reach the agent".
		bh := w.Header()
		bh.Set("Access-Control-Allow-Origin", origin)
		bh.Set("Vary", "Origin")
		bh.Set("Access-Control-Allow-Private-Network", "true")
		bh.Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
		bh.Set("Access-Control-Allow-Headers", "content-type, x-millitop-agent")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		writeJSON(w, http.StatusForbidden, map[string]any{"ok": false, "error": "origin not allowed", "origin": origin})
		return
	}
	h := w.Header()
	h.Set("Access-Control-Allow-Origin", origin)
	h.Set("Vary", "Origin")
	h.Set("Access-Control-Allow-Private-Network", "true")
	if r.Method == http.MethodOptions {
		h.Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
		h.Set("Access-Control-Allow-Headers", "content-type, x-millitop-agent")
		h.Set("Access-Control-Max-Age", "600")
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if r.Header.Get("X-Millitop-Agent") != "1" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"ok": false, "error": "missing agent header"})
		return
	}
	switch {
	case r.Method == http.MethodGet && r.URL.Path == "/status":
		s.mu.Lock()
		scheduled := s.pending != nil
		s.mu.Unlock()
		writeJSON(w, http.StatusOK, map[string]any{
			"ok": true, "agent": "millitop-pc-agent", "version": agentVersion,
			"keepAwake": s.actions.KeepAwakeOn(), "screenOffScheduled": scheduled,
		})
	case r.Method == http.MethodPost && r.URL.Path == "/screen-off":
		var body struct {
			DelaySeconds int `json:"delaySeconds"`
		}
		if !readBody(w, r, &body) {
			return
		}
		if body.DelaySeconds < 0 || body.DelaySeconds > maxDelaySecs {
			writeJSON(w, http.StatusBadRequest, map[string]any{"ok": false, "error": "delaySeconds must be 0 to 3600"})
			return
		}
		if body.DelaySeconds == 0 {
			s.cancel()
			if err := s.actions.ScreenOff(); err != nil {
				writeJSON(w, http.StatusInternalServerError, map[string]any{"ok": false, "error": err.Error()})
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{"ok": true, "scheduled": 0})
			return
		}
		s.schedule(time.Duration(body.DelaySeconds) * time.Second)
		writeJSON(w, http.StatusOK, map[string]any{"ok": true, "scheduled": body.DelaySeconds})
	case r.Method == http.MethodPost && r.URL.Path == "/cancel":
		s.cancel()
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	case r.Method == http.MethodPost && r.URL.Path == "/lock":
		if err := s.actions.Lock(); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	case r.Method == http.MethodPost && r.URL.Path == "/keep-awake":
		var body struct {
			On bool `json:"on"`
		}
		if !readBody(w, r, &body) {
			return
		}
		if err := s.actions.KeepAwake(body.On); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true, "keepAwake": body.On})
	default:
		writeJSON(w, http.StatusNotFound, map[string]any{"ok": false, "error": "unknown request"})
	}
}

func readBody(w http.ResponseWriter, r *http.Request, into any) bool {
	data, err := io.ReadAll(io.LimitReader(r.Body, 1024))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"ok": false, "error": "unreadable body"})
		return false
	}
	if len(strings.TrimSpace(string(data))) == 0 {
		return true
	}
	if err := json.Unmarshal(data, into); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"ok": false, "error": "invalid json"})
		return false
	}
	return true
}

func (s *Server) schedule(after time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.pending != nil {
		s.pending.Stop()
	}
	var timer *time.Timer
	timer = time.AfterFunc(after, func() {
		s.mu.Lock()
		if s.pending == timer {
			s.pending = nil
		}
		s.mu.Unlock()
		_ = s.actions.ScreenOff()
	})
	s.pending = timer
}

func (s *Server) cancel() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.pending != nil {
		s.pending.Stop()
		s.pending = nil
	}
}
