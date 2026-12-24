package main

import (
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

type obj = map[string]any

var invalid = errors.New("Ссылка или параметры не поддерживаются.")
var uuid = regexp.MustCompile("(?i)^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")
var domain = regexp.MustCompile("^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$")

func clean(s string) bool    { return utf8.ValidString(s) && strings.IndexFunc(s, unicode.IsControl) < 0 }
func hostname(s string) bool { return domain.MatchString(s) || net.ParseIP(s) != nil }

type parsed struct {
	Name, Address, Kind string
	Chain               obj
}

func parse(raw string) (parsed, error) {
	var empty parsed
	bad := func() (parsed, error) { return empty, invalid }
	if len(raw) > 4096 || !clean(raw) {
		return bad()
	}
	u, e := url.Parse(raw)
	if e != nil || !hostname(u.Hostname()) || u.Path != "" && u.Path != "/" || !clean(u.Fragment) || len(u.Fragment) > 180 {
		return bad()
	}
	port, e := strconv.Atoi(u.Port())
	if e != nil || port < 1 || port > 65535 {
		return bad()
	}
	q, e := url.ParseQuery(u.RawQuery)
	if e != nil {
		return bad()
	}
	for k, v := range q {
		if len(v) != 1 || !clean(v[0]) || !clean(k) {
			return bad()
		}
	}
	take := func(k, def string) string {
		s := q.Get(k)
		delete(q, k)
		if s == "" {
			return def
		}
		return s
	}
	name := u.Fragment
	if name == "" {
		name = u.Hostname()
	}
	user := u.User.Username()
	pass, has := u.User.Password()
	if !clean(user) || !clean(pass) {
		return bad()
	}
	var p obj
	security := "none"
	transport := "tcp"
	vision := false
	switch u.Scheme {
	case "socks5", "http", "https":
		typ := "http"
		if u.Scheme == "socks5" {
			typ = "socks"
		}
		p = obj{"type": typ}
		if u.User != nil {
			if user == "" || !has || pass == "" {
				return bad()
			}
			p["username"] = user
			p["password"] = pass
		}
		if u.Scheme == "https" {
			security = "tls"
		}
	case "trojan", "vless":
		if user == "" || has {
			return bad()
		}
		if u.Scheme == "trojan" {
			security = "tls"
			p = obj{"type": "trojan", "password": user}
		} else {
			if !uuid.MatchString(user) || take("encryption", "none") != "none" {
				return bad()
			}
			p = obj{"type": "vless", "user_id": user}
			flow := take("flow", "")
			if flow != "" && flow != "xtls-rprx-vision" {
				return bad()
			}
			vision = flow != ""
		}
		security = take("security", security)
		transport = take("type", "tcp")
		if u.Scheme == "trojan" && security != "tls" {
			return bad()
		}
		if transport == "raw" {
			transport = "tcp"
		}
		if transport != "tcp" && vision {
			return bad()
		}
		if transport == "ws" || transport == "xhttp" {
			path := take("path", "/")
			host := take("host", "")
			if !strings.HasPrefix(path, "/") || host != "" && !hostname(host) {
				return bad()
			}
			if transport == "ws" {
				p = obj{"type": "websocket", "matching_path": path, "protocol": p}
				if host != "" {
					p["matching_headers"] = obj{"Host": host}
				}
			} else {
				mode := take("mode", "auto")
				switch mode {
				case "auto", "packet-up", "stream-up", "stream-one":
				default:
					return bad()
				}
				p = obj{"type": "xhttp", "path": path, "mode": mode, "protocol": p}
				if host != "" {
					p["host"] = host
				}
			}
		} else if transport != "tcp" || take("headerType", "none") != "none" {
			return bad()
		}
	default:
		return bad()
	}
	switch security {
	case "none":
		if vision {
			return bad()
		}
	case "tls", "reality":
		sni := take("sni", u.Hostname())
		if !hostname(sni) {
			return bad()
		}
		fp := take("fp", "")
		if fp != "" && fp != "chrome" {
			return bad()
		}
		if security == "tls" {
			if vision {
				return bad()
			}
			p = obj{"type": "tls", "verify": true, "sni_hostname": sni, "protocol": p}
			if a := take("alpn", ""); a != "" {
				p["alpn_protocols"] = strings.Split(a, ",")
			}
		} else {
			pk := take("pbk", "")
			buf, err := base64.RawURLEncoding.DecodeString(pk)
			sid := take("sid", "")
			_, err2 := hex.DecodeString(sid)
			if err != nil || len(buf) != 32 || err2 != nil || len(sid) > 16 || take("spx", "/") != "/" {
				return bad()
			}
			p = obj{"type": "reality", "public_key": pk, "short_id": sid, "sni_hostname": sni, "vision": vision, "protocol": p}
		}
	}
	if len(q) > 0 {
		return bad()
	}
	address := net.JoinHostPort(u.Hostname(), strconv.Itoa(port))
	kind := strings.ToUpper(u.Scheme)
	if security != "none" && u.Scheme != "https" {
		kind += " · " + strings.ToUpper(security)
	}
	if transport != "tcp" {
		kind += " · " + strings.ToUpper(transport)
	}
	if u.Query().Get("fp") != "" {
		kind += " · FP ядра"
	}
	return parsed{name, address, kind, obj{"address": address, "protocol": p}}, nil
}
func rules(id string, p parsed) string {
	if id == "" {
		return ""
	}
	b, _ := json.Marshal(p.Chain)
	return "  rules:\n    - masks: {any_destination: true}\n      action: allow\n      client_chain: " + string(b) + "\n# profile " + id + "\n"
}
func decodeList(data string) ([]string, error) {
	data = strings.TrimSpace(strings.TrimPrefix(data, "\ufeff"))
	if !strings.Contains(data, "://") {
		v := strings.Join(strings.Fields(data), "")
		for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
			if b, err := enc.DecodeString(v); err == nil {
				data = string(b)
				break
			}
		}
	}
	out := []string{}
	seen := map[string]bool{}
	for _, line := range strings.Split(data, "\n") {
		raw := strings.TrimSpace(line)
		if raw == "" || seen[raw] {
			continue
		}
		if _, e := parse(raw); e != nil || len(out) >= 256 {
			return nil, invalid
		}
		seen[raw] = true
		out = append(out, raw)
	}
	if len(out) == 0 {
		return nil, invalid
	}
	return out, nil
}
