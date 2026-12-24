package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAPI(t *testing.T) {
	for _, c := range []struct {
		path, body, origin, key string
		code                    int
		cmd                     string
	}{
		{"/api/status", "", "", "", 401, ""},
		{"/api/status", "", "", "ok", 200, "status"},
		{"/api/logs", "", "", "ok", 200, "logs"},
		{"/api/core", `{"action":"stop"}`, "http://example.org", "ok", 403, ""},
		{"/api/core", `{"action":"shutdown"}`, "http://" + host, "ok", 400, ""},
		{"/api/core", `{"action":"port","port":3636}`, "http://" + host, "ok", 400, ""},
		{"/api/core", `{"action":"port","port":39187}`, "http://" + host, "ok", 204, "port 39187"},
		{"/api/core", `{"action":"restart"}`, "http://" + host, "ok", 204, "restart"},
	} {
		method := "GET"
		if c.body != "" {
			method = "POST"
		}
		r := httptest.NewRequest(method, "http://"+host+c.path, strings.NewReader(c.body))
		r.Header.Set("Authorization", "Bearer "+c.key)
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("Origin", c.origin)
		w := httptest.NewRecorder()
		got := ""
		handler("ok", func(cmd string) (string, error) { got = cmd; return "running=true port=1080 pid=123", nil })(w, r)
		if w.Code != c.code || got != c.cmd {
			t.Fatalf("%+v => %d %q", c, w.Code, got)
		}
	}
}
