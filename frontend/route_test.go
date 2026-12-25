package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestTrialLimits(t *testing.T) {
	v := networkView{Forward: "1", TUN: "present", NAT: "absent", UDP: "absent", LAN: []neighbor{{"192.168.1.3", "02:00:00:00:00:01"}}}
	r := routeRequest{"start", v.LAN[0].IP, "1.1.1.1", v.LAN[0].MAC}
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
	r.Target = "8.8.8.8"
	if _, _, e := plan(r, v); e == nil {
		t.Fatal("proxy as target")
	}
}
