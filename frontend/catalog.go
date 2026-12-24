package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type serverEntry struct{ ID, Source, Link, Label string }
type feed struct {
	ID, Name, URL string
	Hours         int
	Last, Attempt int64
	Error         string
}
type catalog struct {
	Servers []serverEntry
	Feeds   []feed
}
type change struct {
	Action, ID, Name, Value string
	Hours                   int
}

var mu sync.Mutex
var unavailable = errors.New("Не удалось применить настройки. Проверьте журнал и состояние ядра.")
var chosen = errors.New("Сначала выберите другой выход или Direct.")

func configPath(name string) string {
	root := os.Getenv("SK_PREFIX")
	if root == "" {
		root = "/opt"
	}
	return filepath.Join(root, "etc/shoes-keenetic", name)
}
func readCatalog() (catalog, string, error) {
	var c catalog
	var active string
	data, e := os.ReadFile(configPath("catalog.json"))
	if e == nil {
		if json.Unmarshal(data, &c) != nil {
			return c, "", unavailable
		}
	} else if !os.IsNotExist(e) {
		return c, "", unavailable
	}
	b, e := os.ReadFile(configPath("active.rules"))
	if e != nil && !os.IsNotExist(e) {
		return c, "", unavailable
	}
	if len(b) > 0 {
		_, id, ok := strings.Cut(string(b), "\n# profile ")
		if !ok {
			return c, "", unavailable
		}
		active = strings.TrimSpace(id)
	}
	return c, active, nil
}
func save(c catalog) error {
	if len(c.Servers) > 1024 || len(c.Feeds) > 16 {
		return errors.New("Лимит — 1024 сервера и 16 подписок.")
	}
	b, _ := json.Marshal(c)
	tmp := configPath("catalog.new")
	if os.WriteFile(tmp, b, 0600) != nil || os.Rename(tmp, configPath("catalog.json")) != nil {
		return unavailable
	}
	return nil
}
func public(ip netip.Addr) bool {
	ip = ip.Unmap()
	if !ip.IsGlobalUnicast() || ip.IsPrivate() || ip.IsLoopback() {
		return false
	}
	for _, prefix := range []string{"0.0.0.0/8", "100.64.0.0/10", "192.0.0.0/24", "192.0.2.0/24", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "240.0.0.0/4", "::/96", "64:ff9b::/96", "2002::/16", "2001:db8::/32"} {
		if netip.MustParsePrefix(prefix).Contains(ip) {
			return false
		}
	}
	return true
}
func dial(ctx context.Context, network, addr string) (net.Conn, error) {
	host, port, e := net.SplitHostPort(addr)
	if e != nil {
		return nil, invalid
	}
	ips, e := net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	if e != nil {
		return nil, invalid
	}
	for _, ip := range ips {
		if !public(ip) {
			continue
		}
		d := net.Dialer{Timeout: 3 * time.Second}
		conn, err := d.DialContext(ctx, network, net.JoinHostPort(ip.String(), port))
		if err == nil {
			return conn, nil
		}
	}
	return nil, invalid
}
func download(raw string) ([]string, error) {
	return fetchList(raw, dial)
}
func fetchList(raw string, connect func(context.Context, string, string) (net.Conn, error)) ([]string, error) {
	u, e := url.Parse(raw)
	if e != nil || len(raw) > 4096 || !hostname(u.Hostname()) || u.User != nil || u.Fragment != "" || (u.Scheme != "https" && u.Scheme != "http") {
		return nil, invalid
	}
	client := http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{DialContext: connect, DisableKeepAlives: true, MaxResponseHeaderBytes: 32768},
		CheckRedirect: func(r *http.Request, via []*http.Request) error {
			if len(via) > 3 || r.URL.User != nil || r.URL.Scheme != "https" || !strings.EqualFold(r.URL.Hostname(), u.Hostname()) {
				return invalid
			}
			return nil
		}}
	r, e := client.Get(raw)
	if e != nil {
		return nil, errors.New("Источник недоступен. Проверьте URL, DNS и сертификат.")
	}
	defer r.Body.Close()
	if r.StatusCode != 200 {
		return nil, errors.New("Источник вернул ошибку HTTP.")
	}
	b, e := io.ReadAll(io.LimitReader(r.Body, 524289))
	if e != nil || len(b) > 524288 {
		return nil, errors.New("Ошибка загрузки или размер больше 512 КиБ.")
	}
	return decodeList(string(b))
}
func (c *catalog) replace(source string, links []string, active string) error {
	keep := []serverEntry{}
	old := map[string]serverEntry{}
	for _, s := range c.Servers {
		if s.Source == source {
			old[s.Link] = s
		} else {
			keep = append(keep, s)
		}
	}
	for _, raw := range links {
		s, ok := old[raw]
		if !ok {
			s = serverEntry{rand.Text(), source, raw, ""}
		}
		delete(old, raw)
		keep = append(keep, s)
	}
	for _, s := range old {
		if s.ID == active {
			return chosen
		}
	}
	if len(keep) > 1024 {
		return errors.New("Слишком много серверов.")
	}
	c.Servers = keep
	return nil
}
func (c *catalog) sync(i int, active string) error {
	f := &c.Feeds[i]
	f.Attempt = time.Now().Unix()
	list, e := download(f.URL)
	if e == nil {
		e = c.replace(f.ID, list, active)
	}
	if e != nil {
		f.Error = e.Error()
		return e
	}
	f.Last = f.Attempt
	f.Error = ""
	return nil
}
func scheduler() {
	for now := range time.Tick(time.Minute) {
		mu.Lock()
		c, id, e := readCatalog()
		if e == nil {
			for i, f := range c.Feeds {
				if f.Hours > 0 && now.Unix()-f.Attempt >= int64(f.Hours)*3600 {
					c.sync(i, id)
					save(c)
					break
				}
			}
		}
		mu.Unlock()
	}
}
func (c catalog) view(active string) any {
	servers := []obj{}
	feeds := []obj{}
	counts := map[string]int{}
	for _, s := range c.Servers {
		p, e := parse(s.Link)
		if e != nil {
			continue
		}
		if s.Label != "" {
			p.Name = s.Label
		}
		counts[s.Source]++
		servers = append(servers, obj{"id": s.ID, "source": s.Source, "name": p.Name, "address": p.Address, "kind": p.Kind})
	}
	for _, f := range c.Feeds {
		feeds = append(feeds, obj{"id": f.ID, "name": f.Name, "hours": f.Hours, "last": f.Last, "error": f.Error, "count": counts[f.ID]})
	}
	return obj{"servers": servers, "feeds": feeds, "active": active}
}
func apply(id string, p parsed, call func(string) (string, error)) error {
	tmp := configPath("next.rules")
	if os.WriteFile(tmp, []byte(rules(id, p)), 0600) != nil {
		return unavailable
	}
	if _, e := call("apply"); e != nil {
		return unavailable
	}
	return nil
}
func mutate(x change, call func(string) (string, error)) (any, error) {
	c, active, e := readCatalog()
	if e != nil {
		return nil, e
	}
	x.Name = strings.TrimSpace(x.Name)
	x.Value = strings.TrimSpace(x.Value)
	if len(x.Name) > 120 || !clean(x.Name) || x.Hours < 0 || x.Hours > 720 {
		return nil, invalid
	}
	switch x.Action {
	case "list":
		return c.view(active), nil
	case "import":
		links, e := decodeList(x.Value)
		if e != nil {
			return nil, e
		}
		for _, link := range links {
			c.Servers = append(c.Servers, serverEntry{rand.Text(), "", link, x.Name})
		}
	case "select":
		var p parsed
		if x.ID != "" {
			found := false
			for _, s := range c.Servers {
				if s.ID == x.ID {
					p, e = parse(s.Link)
					if e != nil {
						return nil, e
					}
					found = true
					break
				}
			}
			if !found {
				return nil, invalid
			}
		}
		if e = apply(x.ID, p, call); e != nil {
			return nil, e
		}
		return c.view(x.ID), nil
	case "probe", "copy", "edit", "delete":
		found := false
		for i, s := range c.Servers {
			if s.ID != x.ID {
				continue
			}
			found = true
			switch x.Action {
			case "probe":
				p, e := parse(s.Link)
				if e != nil {
					return nil, e
				}
				ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
				defer cancel()
				start := time.Now()
				conn, e := dial(ctx, "tcp", p.Address)
				if e != nil {
					return nil, errors.New("TCP недоступен или адрес не публичный.")
				}
				conn.Close()
				return obj{"ms": time.Since(start).Milliseconds()}, nil
			case "copy":
				s.Source = ""
				s.ID = rand.Text()
				c.Servers = append(c.Servers, s)
			case "edit":
				if x.Value != "" {
					if s.ID == active {
						return nil, chosen
					}
					if s.Source != "" {
						return nil, invalid
					}
					if _, e = parse(x.Value); e != nil {
						return nil, e
					}
					s.Link = x.Value
				}
				s.Label = x.Name
				c.Servers[i] = s
			case "delete":
				if s.ID == active {
					return nil, chosen
				}
				if s.Source != "" {
					return nil, invalid
				}
				c.Servers = append(c.Servers[:i], c.Servers[i+1:]...)
			}
			break
		}
		if !found {
			return nil, invalid
		}
	case "subscribe":
		if x.Name == "" || len(c.Feeds) >= 16 {
			return nil, invalid
		}
		c.Feeds = append(c.Feeds, feed{ID: rand.Text(), Name: x.Name, URL: x.Value, Hours: x.Hours})
		if e = c.sync(len(c.Feeds)-1, active); e != nil {
			return nil, e
		}
	case "sync", "interval", "unsubscribe":
		found := false
		for i, f := range c.Feeds {
			if f.ID != x.ID {
				continue
			}
			found = true
			switch x.Action {
			case "sync":
				if e = c.sync(i, active); e != nil {
					if save(c) != nil {
						return nil, unavailable
					}
					return nil, e
				}
			case "interval":
				c.Feeds[i].Hours = x.Hours
			case "unsubscribe":
				if e = c.replace(f.ID, nil, active); e != nil {
					return nil, e
				}
				c.Feeds = append(c.Feeds[:i], c.Feeds[i+1:]...)
			}
			break
		}
		if !found {
			return nil, invalid
		}
	default:
		return nil, invalid
	}
	if e = save(c); e != nil {
		return nil, e
	}
	return c.view(active), nil
}
