package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

type routeRequest struct{ Action, Client, Target, MAC, Protocol string }
type trialView struct {
	Busy, Ready          bool
	Client, Target, Note string
	Protocol             string
	Port                 int
	TX, RX               int64
}

var trial struct {
	sync.Mutex
	view trialView
	dir  string
	done chan struct{}
}

func routeStatus() trialView {
	trial.Lock()
	defer trial.Unlock()
	v := trial.view
	if v.Ready {
		counter := func(n string) int64 {
			b, _ := os.ReadFile("/sys/class/net/sktrial/statistics/" + n + "_packets")
			a, _ := strconv.ParseInt(strings.TrimSpace(string(b)), 10, 64)
			return a
		}
		v.TX = counter("tx")
		v.RX = counter("rx")
	}
	return v
}
func eligible(req routeRequest, v networkView) bool {
	ip, e := netip.ParseAddr(req.Target)
	return e == nil && ip.Is4() && public(ip) && ip.String() == req.Target && knownClient(req, v)
}
func knownClient(req routeRequest, v networkView) bool {
	if v.Forward != "1" || v.TUN != "present" || v.NAT != "absent" || v.UDP != "absent" {
		return false
	}
	for _, n := range v.LAN {
		if n.IP == req.Client && n.MAC == req.MAC {
			return true
		}
	}
	return false
}
func plan(req routeRequest, v networkView) (string, int, error) {
	var chain obj
	if req.Protocol != "" && req.Protocol != "tcp" && req.Protocol != "udp" && req.Protocol != "both" {
		return "", 0, unavailable
	}
	udp := req.Protocol == "udp" || req.Protocol == "both"
	extra := ""
	port := 443
	if req.Action == "check" {
		req.Target = "192.0.2.123"
		port = 39772
		// Only the fixed, local responder is allowed in the synthetic test.
		if !knownClient(req, v) || os.Getenv("SK_TRACE_TEST") != "1" {
			return "", 0, unavailable
		}
		chain = obj{"address": "127.0.0.1:39771", "protocol": obj{"type": "http"}}
		if udp {
			var b [16]byte
			if _, err := rand.Read(b[:]); err != nil {
				return "", 0, unavailable
			}
			b[6] = b[6]&15 | 64
			b[8] = b[8]&63 | 128
			id := fmt.Sprintf("%x-%x-%x-%x-%x", b[:4], b[4:6], b[6:8], b[8:10], b[10:])
			chain = obj{"address": "127.0.0.1:39774", "protocol": obj{"type": "vless", "user_id": id}}
			extra = fmt.Sprintf("- address: '127.0.0.1:39774'\n  protocol: {type: vless, user_id: '%s', udp_enabled: true}\n  rules:\n    - masks: '192.0.2.123/32'\n      action: allow\n      override_address: '127.0.0.1:39775'\n      client_chain: direct\n    - masks: {any_destination: true}\n      action: block\n", id)
		}
	} else {
		if req.Action != "start" || !eligible(req, v) {
			return "", 0, errors.New("Устройство или адрес недоступны, либо включён другой перехват.")
		}
		c, id, e := readCatalog()
		if e != nil {
			return "", 0, e
		}
		for _, s := range c.Servers {
			if s.ID != id {
				continue
			}
			p, e := parse(s.Link)
			if e != nil {
				return "", 0, e
			}
			if udp && !strings.HasPrefix(p.Kind, "VLESS") {
				return "", 0, errors.New("Для UDP выберите сервер VLESS с поддержкой XUDP.")
			}
			name, _, _ := net.SplitHostPort(p.Address)
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()
			ips, e := net.DefaultResolver.LookupNetIP(ctx, "ip", name)
			if e != nil || len(ips) == 0 {
				return "", 0, errors.New("Не удалось разрешить адрес прокси.")
			}
			for _, ip := range ips {
				if !public(ip) || ip.Unmap().String() == req.Target {
					return "", 0, errors.New("Адрес прокси должен быть публичным и отличаться от назначения.")
				}
			}
			chain = p.Chain
			break
		}
		if chain == nil {
			return "", 0, errors.New("Сначала выберите сервер в разделе «Прокси».")
		}
	}
	b, _ := json.Marshal(chain)
	return fmt.Sprintf("- device_name: sktrial\n  address: '198.18.253.45'\n  netmask: '255.255.255.255'\n  mtu: 1400\n  segmentation_offload: false\n  tcp_enabled: %t\n  udp_enabled: %t\n  icmp_enabled: false\n  rules:\n    - masks: '%s/32'\n      action: allow\n      client_chain: %s\n    - masks: {any_destination: true}\n      action: block\n", req.Protocol != "udp", udp, req.Target, b) + extra, port, nil
}
func stopTrial() error {
	trial.Lock()
	dir, done, active := trial.dir, trial.done, trial.view.Busy
	trial.Unlock()
	if !active {
		return nil
	}
	if os.WriteFile(filepath.Join(dir, "stop"), nil, 0600) != nil {
		return unavailable
	}
	select {
	case <-done:
		if routeStatus().Busy {
			return errors.New("Очистка не подтверждена.")
		}
		return nil
	case <-time.After(6 * time.Second):
		return unavailable
	}
}
func routeAction(req routeRequest) error {
	if req.Protocol == "" {
		req.Protocol = "tcp"
	}
	if req.Action == "stop" {
		return stopTrial()
	}
	if routeStatus().Busy || os.Getenv("SK_PREVIEW") != "1" {
		return unavailable
	}
	if req.Action == "check" {
		req.Target = "192.0.2.123"
	}
	config, port, e := plan(req, network())
	if e != nil {
		return e
	}
	root := os.Getenv("SK_PREFIX")
	if !filepath.IsAbs(root) {
		return unavailable
	}
	dir, e := os.MkdirTemp(root, "trial-")
	if e != nil {
		return unavailable
	}
	script, _ := files.ReadFile("route.sh")
	if os.WriteFile(filepath.Join(dir, "tun.yaml"), []byte(config), 0600) != nil {
		os.RemoveAll(dir)
		return unavailable
	}
	cmd := exec.Command("sh", "-c", strings.ReplaceAll(string(script), "\r", ""), "trial", req.Client, req.Target, strconv.Itoa(port), req.MAC, strconv.Itoa(os.Getpid()), req.Protocol)
	cmd.Dir = dir
	if cmd.Start() != nil {
		os.RemoveAll(dir)
		return unavailable
	}
	done := make(chan struct{})
	trial.Lock()
	trial.dir = dir
	trial.done = done
	trial.view = trialView{Busy: true, Client: req.Client, Target: req.Target, Port: port, Note: "Запуск", Protocol: req.Protocol}
	trial.Unlock()
	go func() {
		err := cmd.Wait()
		_, verified := os.Stat(filepath.Join(dir, "clean"))
		trial.Lock()
		defer trial.Unlock()
		trial.view.Ready = false
		if verified == nil {
			trial.view.Busy = false
			trial.view.Note = "Правила удалены"
			if err != nil {
				stage, _ := os.ReadFile(filepath.Join(dir, "stage"))
				trial.view.Note = "Проверка прервана (" + strings.TrimSpace(string(stage)) + "). Временных правил нет."
			}
			os.RemoveAll(dir)
		} else {
			trial.view.Note = "Не удалось подтвердить очистку. Проверьте sktrial."
		}
		close(done)
	}()
	for i := 0; i < 60; i++ {
		select {
		case <-done:
			return unavailable
		case <-time.After(100 * time.Millisecond):
		}
		if _, e := os.Stat(filepath.Join(dir, "ready")); e == nil {
			trial.Lock()
			if trial.view.Busy {
				trial.view.Ready = true
				trial.view.Note = "Правила включены"
			}
			trial.Unlock()
			return nil
		}
	}
	stopTrial()
	return unavailable
}
