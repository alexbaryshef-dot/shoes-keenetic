package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

func TestTrialLimits(t *testing.T) {
	v := networkView{Forward: "1", TUN: "present", NAT: "absent", UDP: "absent", LAN: []neighbor{{"192.168.1.3", "02:00:00:00:00:01"}}}
	r := routeRequest{"start", v.LAN[0].IP, "1.1.1.1", v.LAN[0].MAC, "tcp"}
	if !eligible(r, v) {
		t.Fatal("valid selection rejected")
	}
	for _, ip := range []string{"127.0.0.1", "192.168.1.1", "::1", "10.0.0.7", "192.0.2.123", "224.0.0.1", "1.1.1.1/24", "8.8.8.8;id"} {
		bad := r
		bad.Target = ip
		if eligible(bad, v) {
			t.Fatal(ip)
		}
	}
	bad := r
	bad.MAC = "02:00:00:00:00:03"
	if eligible(bad, v) {
		t.Fatal("wrong device")
	}
	v.NAT = "detected"
	if eligible(r, v) {
		t.Fatal("AWGM")
	}
	v.NAT = "absent"
	v.UDP = "unknown"
	if eligible(r, v) {
		t.Fatal("uncertain")
	}
	v.UDP = "absent"
	t.Setenv("SK_PREFIX", t.TempDir())
	os.MkdirAll(filepath.Dir(configPath("active.rules")), 0700)
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("missing proxy")
	}
	c := catalog{Servers: []serverEntry{{"a", "", "socks5://8.8.8.8:8080", ""}}}
	if save(c) != nil {
		t.Fatal("save")
	}
	os.WriteFile(configPath("active.rules"), []byte("\n# profile a\n"), 0600)
	cfg, p, e := plan(r, v)
	if e != nil || p != 443 || !strings.Contains(cfg, "1.1.1.1/32") || !strings.Contains(cfg, "action: block") {
		t.Fatal(e)
	}
	r.Protocol = "udp"
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("UDP with SOCKS profile")
	}
	c.Servers[0].Link = "vless://11111111-1111-4111-8111-111111111111@8.8.8.8:443?security=tls&sni=example.org"
	if err := save(c); err != nil {
		t.Fatal(err)
	}
	for _, proto := range []string{"tcp", "udp", "both"} {
		r.Protocol = proto
		cfg, p, e = plan(r, v)
		if e != nil || p != 443 || !strings.Contains(cfg, "1.1.1.1/32") || strings.Contains(cfg, "override_address") {
			t.Fatalf("profile %s: %v", proto, e)
		}
		checkConfig(t, cfg, proto)
	}
	r.Target = "8.8.8.8"
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("proxy as target")
	}
	r.Action = "device"
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("device must explicitly omit the target")
	}
	r.Target = ""
	var bypass []string
	cfg, p, e = makePlan(r, v, &bypass)
	if e != nil || p != 0 || len(bypass) != 1 || bypass[0] != "8.8.8.8/32" || !strings.Contains(cfg, "'0.0.0.0/0'") {
		t.Fatal("device plan", e)
	}
	checkConfig(t, cfg, "device")
	r.Action = "start"
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("empty target must not select device mode")
	}
}
func TestTrialUDP(t *testing.T) {
	v := networkView{Forward: "1", TUN: "present", NAT: "absent", UDP: "absent", LAN: []neighbor{{"192.168.1.3", "02:00:00:00:00:01"}}}
	r := routeRequest{"check", v.LAN[0].IP, "192.0.2.123", v.LAN[0].MAC, "both"}
	t.Setenv("SK_TRACE_TEST", "")
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("diagnostics exposed")
	}
	t.Setenv("SK_TRACE_TEST", "1")
	for _, proto := range []string{"tcp", "udp", "both", "invalid"} {
		r.Protocol = proto
		cfg, port, e := plan(r, v)
		if proto == "invalid" {
			if e == nil {
				t.Fatal("invalid transport")
			}
			continue
		}
		if e != nil || port != 39772 || !strings.Contains(cfg, "tcp_enabled: "+strconv.FormatBool(proto != "udp")) || !strings.Contains(cfg, "udp_enabled: "+strconv.FormatBool(proto != "tcp")) {
			t.Fatalf("bad plan %s", proto)
		}
		checkConfig(t, cfg, proto)
	}
}
func checkConfig(t *testing.T, cfg, proto string) {
	t.Helper()
	if core := os.Getenv("TEST_SHOES"); core != "" {
		path := filepath.Join(t.TempDir(), "trial.yaml")
		if err := os.WriteFile(path, []byte(cfg), 0600); err != nil {
			t.Fatal(err)
		}
		if err := exec.Command(core, "check", path).Run(); err != nil {
			t.Fatalf("Shoes refused %s config", proto)
		}
	}
}
