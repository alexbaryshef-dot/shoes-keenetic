package main

import (
	"crypto/rand"
	"crypto/subtle"
	"embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

//go:embed index.html app.js style.css route.sh
var files embed.FS

var host = "127.0.0.1:3636"

func control(cmd string) (string, error) {
	root := os.Getenv("SK_PREFIX")
	if root == "" {
		root = "/opt"
	}
	s, err := net.DialTimeout("unix", filepath.Join(root, "var/shoes-keenetic/control"), time.Second)
	if err != nil {
		return "", err
	}
	defer s.Close()
	s.SetDeadline(time.Now().Add(18 * time.Second))
	if _, err = io.WriteString(s, cmd); err != nil {
		return "", err
	}
	if err = s.(*net.UnixConn).CloseWrite(); err != nil {
		return "", err
	}
	b, err := io.ReadAll(io.LimitReader(s, 70000))
	if err != nil || len(b) == 0 || strings.HasPrefix(string(b), "error") {
		return "", fmt.Errorf("command failed")
	}
	return string(b), nil
}

type state struct {
	Running                  bool
	Port, PID                int
	Arch                     string
	Total, Available, Uptime int64
}

func status(call func(string) (string, error)) (state, error) {
	var v state
	text, err := call("status")
	if err != nil {
		return v, err
	}
	if _, err = fmt.Sscanf(text, "running=%t port=%d pid=%d", &v.Running, &v.Port, &v.PID); err != nil {
		return v, err
	}
	v.Arch = runtime.GOARCH
	b, _ := os.ReadFile("/proc/meminfo")
	for _, line := range strings.Split(string(b), "\n") {
		fmt.Sscanf(line, "MemTotal: %d", &v.Total)
		fmt.Sscanf(line, "MemAvailable: %d", &v.Available)
	}
	b, _ = os.ReadFile("/proc/uptime")
	fmt.Sscanf(string(b), "%d", &v.Uptime)
	return v, nil
}
func handler(key string, call func(string) (string, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Content-Security-Policy", "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'")
		h.Set("Referrer-Policy", "no-referrer")
		fail := func(code int) { http.Error(w, http.StatusText(code), code) }
		if r.Host != host || r.URL.RawQuery != "" {
			fail(403)
			return
		}
		p := r.URL.Path
		if r.Method == "GET" && (p == "/" || p == "/app.js" || p == "/style.css") {
			name := p[1:]
			if name == "" {
				name = "index.html"
			}
			b, _ := files.ReadFile(name)
			h.Set("Content-Type", map[string]string{"index.html": "text/html", "app.js": "text/javascript", "style.css": "text/css"}[name]+"; charset=utf-8")
			w.Write(b)
			return
		}
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+key)) != 1 {
			fail(401)
			return
		}
		if origin := r.Header.Get("Origin"); origin != "" && origin != "http://"+host {
			fail(403)
			return
		}
		h.Set("Content-Type", "application/json")
		switch {
		case r.Method == "POST" && p == "/api/route":
			if r.Header.Get("Origin") != "http://"+host || r.Header.Get("Content-Type") != "application/json" {
				fail(403)
				return
			}
			var req routeRequest
			d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 512))
			d.DisallowUnknownFields()
			if d.Decode(&req) != nil || d.Decode(new(any)) != io.EOF {
				fail(400)
				return
			}
			if !mu.TryLock() {
				fail(429)
				return
			}
			defer mu.Unlock()
			if err := routeAction(req); err != nil {
				w.WriteHeader(422)
				json.NewEncoder(w).Encode(obj{"error": err.Error()})
				return
			}
			json.NewEncoder(w).Encode(routeStatus())
		case r.Method == "GET" && p == "/api/network":
			json.NewEncoder(w).Encode(network())
		case r.Method == "POST" && p == "/api/catalog":
			if r.Header.Get("Origin") != "http://"+host || r.Header.Get("Content-Type") != "application/json" {
				fail(403)
				return
			}
			var x change
			d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 600000))
			d.DisallowUnknownFields()
			if d.Decode(&x) != nil || d.Decode(new(any)) != io.EOF {
				fail(400)
				return
			}
			if !mu.TryLock() {
				fail(429)
				return
			}
			defer mu.Unlock()
			if x.Action == "select" && routeStatus().Busy {
				fail(409)
				return
			}
			result, e := mutate(x, call)
			if e != nil {
				w.WriteHeader(422)
				json.NewEncoder(w).Encode(obj{"error": e.Error()})
				return
			}
			json.NewEncoder(w).Encode(result)
		case r.Method == "GET" && p == "/api/status":
			v, e := status(call)
			if e != nil {
				fail(503)
				return
			}
			json.NewEncoder(w).Encode(v)
		case r.Method == "GET" && p == "/api/logs":
			v, e := call("logs")
			if e != nil {
				fail(503)
				return
			}
			json.NewEncoder(w).Encode(v)
		case r.Method == "POST" && p == "/api/core":
			if r.Header.Get("Origin") != "http://"+host || r.Header.Get("Content-Type") != "application/json" {
				fail(403)
				return
			}
			var input struct {
				Action string
				Port   int
			}
			d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256))
			d.DisallowUnknownFields()
			if d.Decode(&input) != nil || d.Decode(new(any)) != io.EOF {
				fail(400)
				return
			}
			cmd := input.Action
			switch cmd {
			case "start", "stop", "restart":
			case "port":
				if input.Port < 1024 || input.Port > 65535 || input.Port == 3636 {
					fail(400)
					return
				}
				cmd = fmt.Sprintf("port %d", input.Port)
			default:
				fail(400)
				return
			}
			if !mu.TryLock() {
				fail(429)
				return
			}
			defer mu.Unlock()
			if routeStatus().Busy {
				fail(409)
				return
			}
			if _, e := call(cmd); e != nil {
				fail(409)
				return
			}
			w.WriteHeader(204)
		default:
			fail(404)
		}
	}
}
func main() {
	if p := os.Getenv("SK_LOCAL_PORT"); p == "3637" || p == "3638" {
		host = "127.0.0.1:" + p
	}
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		log.Fatal(err)
	}
	bind := host
	if os.Getenv("SK_PREVIEW") == "1" {
		port, err := strconv.Atoi(os.Getenv("SK_WEB_PORT"))
		if err != nil || port < 37000 || port >= 37500 {
			log.Fatal("invalid preview port")
		}
		bind = fmt.Sprintf("127.0.0.1:%d", port)
	}
	listener, err := net.Listen("tcp", bind)
	if err != nil {
		log.Fatal(err)
	}
	token := hex.EncodeToString(key)
	go scheduler()
	fmt.Println("http://" + host + "/#" + token)
	server := http.Server{Handler: handler(token, control), ReadTimeout: 5 * time.Second, WriteTimeout: 22 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192}
	log.Fatal(server.Serve(listener))
}
