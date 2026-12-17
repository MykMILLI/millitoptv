package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type fakeActions struct {
	screenOff, lock int32
	keep            bool
}

func (f *fakeActions) ScreenOff() error        { atomic.AddInt32(&f.screenOff, 1); return nil }
func (f *fakeActions) Lock() error             { atomic.AddInt32(&f.lock, 1); return nil }
func (f *fakeActions) KeepAwake(on bool) error { f.keep = on; return nil }
func (f *fakeActions) KeepAwakeOn() bool       { return f.keep }

const okOrigin = "https://tvadmin.millitop.net"

func newTest() (*Server, *fakeActions) {
	f := &fakeActions{}
	return NewServer(f, []string{okOrigin}, agentPort), f
}

func do(s *Server, method, path, host, origin, body string, agentHeader bool) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, "http://"+host+path, strings.NewReader(body))
	req.Host = host
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	if agentHeader {
		req.Header.Set("X-Millitop-Agent", "1")
	}
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, req)
	return rec
}

const host = "127.0.0.1:47831"

func TestRejectsOtherOrigins(t *testing.T) {
	s, f := newTest()
	for _, origin := range []string{"https://evil.example", "http://tvadmin.millitop.net", "null"} {
		rec := do(s, "POST", "/screen-off", host, origin, "{}", true)
		if rec.Code != http.StatusForbidden {
			t.Fatalf("origin %q got %d", origin, rec.Code)
		}
	}
	if f.screenOff != 0 {
		t.Fatal("screen was turned off by a blocked origin")
	}
}

func TestRejectsMissingOriginExceptHealth(t *testing.T) {
	s, f := newTest()
	if rec := do(s, "POST", "/screen-off", host, "", "{}", true); rec.Code != http.StatusForbidden {
		t.Fatalf("got %d", rec.Code)
	}
	if rec := do(s, "GET", "/health", host, "", "", false); rec.Code != http.StatusOK {
		t.Fatalf("health got %d", rec.Code)
	}
	if f.screenOff != 0 {
		t.Fatal("acted without origin")
	}
}

func TestRejectsRebindingHost(t *testing.T) {
	s, _ := newTest()
	rec := do(s, "GET", "/status", "evil.example:47831", okOrigin, "", true)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("got %d", rec.Code)
	}
}

func TestPreflightAllowsPrivateNetwork(t *testing.T) {
	s, _ := newTest()
	rec := do(s, "OPTIONS", "/screen-off", host, okOrigin, "", false)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("got %d", rec.Code)
	}
	if rec.Header().Get("Access-Control-Allow-Origin") != okOrigin ||
		rec.Header().Get("Access-Control-Allow-Private-Network") != "true" ||
		!strings.Contains(rec.Header().Get("Access-Control-Allow-Headers"), "x-millitop-agent") {
		t.Fatalf("bad preflight headers: %v", rec.Header())
	}
}

func TestActionNeedsAgentHeader(t *testing.T) {
	s, f := newTest()
	if rec := do(s, "POST", "/screen-off", host, okOrigin, "{}", false); rec.Code != http.StatusBadRequest {
		t.Fatalf("got %d", rec.Code)
	}
	if f.screenOff != 0 {
		t.Fatal("acted without header")
	}
}

func TestScreenOffNowAndLockAndKeepAwake(t *testing.T) {
	s, f := newTest()
	if rec := do(s, "POST", "/screen-off", host, okOrigin, "{}", true); rec.Code != http.StatusOK {
		t.Fatalf("got %d", rec.Code)
	}
	if rec := do(s, "POST", "/lock", host, "https://tvadmin.millitop.net", "", true); rec.Code != http.StatusOK {
		t.Fatalf("got %d", rec.Code)
	}
	if rec := do(s, "POST", "/keep-awake", "localhost:47831", okOrigin, `{"on":true}`, true); rec.Code != http.StatusOK {
		t.Fatalf("got %d", rec.Code)
	}
	if f.screenOff != 1 || f.lock != 1 || !f.keep {
		t.Fatalf("actions not run: %+v", f)
	}
	rec := do(s, "GET", "/status", host, okOrigin, "", true)
	if !strings.Contains(rec.Body.String(), `"keepAwake":true`) {
		t.Fatalf("status: %s", rec.Body.String())
	}
}

func TestDelayedScreenOffCanBeCancelled(t *testing.T) {
	s, f := newTest()
	do(s, "POST", "/screen-off", host, okOrigin, `{"delaySeconds":1}`, true)
	if rec := do(s, "GET", "/status", host, okOrigin, "", true); !strings.Contains(rec.Body.String(), `"screenOffScheduled":true`) {
		t.Fatalf("status: %s", rec.Body.String())
	}
	do(s, "POST", "/cancel", host, okOrigin, "", true)
	time.Sleep(1300 * time.Millisecond)
	if f.screenOff != 0 {
		t.Fatal("cancelled screen-off still ran")
	}
	do(s, "POST", "/screen-off", host, okOrigin, `{"delaySeconds":1}`, true)
	time.Sleep(1400 * time.Millisecond)
	if atomic.LoadInt32(&f.screenOff) != 1 {
		t.Fatal("scheduled screen-off did not run")
	}
}

func TestDelayLimits(t *testing.T) {
	s, _ := newTest()
	if rec := do(s, "POST", "/screen-off", host, okOrigin, `{"delaySeconds":99999}`, true); rec.Code != http.StatusBadRequest {
		t.Fatalf("got %d", rec.Code)
	}
	if rec := do(s, "POST", "/screen-off", host, okOrigin, `{bad`, true); rec.Code != http.StatusBadRequest {
		t.Fatalf("got %d", rec.Code)
	}
}

func TestAnyMillitopSubdomainIsAllowedButNotLookalikes(t *testing.T) {
	s, f := newTest()
	if rec := do(s, "POST", "/lock", host, "https://app.millitop.net", "", true); rec.Code != http.StatusOK {
		t.Fatalf("subdomain got %d", rec.Code)
	}
	for _, origin := range []string{
		"https://millitop.net.evil.example",
		"https://evilmillitop.net",
		"http://app.millitop.net",
		"https://app.millitop.net:8443",
	} {
		if rec := do(s, "POST", "/lock", host, origin, "", true); rec.Code != http.StatusForbidden {
			t.Fatalf("origin %q got %d", origin, rec.Code)
		}
	}
	if f.lock != 1 {
		t.Fatalf("lock ran %d times", f.lock)
	}
}

func TestBlockedPageCanReadWhyButNothingRuns(t *testing.T) {
	s, f := newTest()
	rec := do(s, "POST", "/screen-off", host, "https://other.example", "{}", true)
	if rec.Code != http.StatusForbidden ||
		rec.Header().Get("Access-Control-Allow-Origin") != "https://other.example" ||
		!strings.Contains(rec.Body.String(), "origin not allowed") {
		t.Fatalf("got %d %v %s", rec.Code, rec.Header(), rec.Body.String())
	}
	if f.screenOff != 0 {
		t.Fatal("blocked page ran an action")
	}
}
