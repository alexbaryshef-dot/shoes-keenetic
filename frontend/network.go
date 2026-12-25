package main

import (
	"context"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"strings"
	"time"
)

type neighbor struct{ IP, MAC string }
type networkView struct {
	Trial                  trialView
	LAN                    []neighbor
	NAT, UDP, Forward, TUN string
}

func neighbors(raw string) []neighbor {
	result := []neighbor{}
	for _, line := range strings.Split(raw, "\n") {
		f := strings.Fields(line)
		if len(f) != 6 || f[5] != "br0" || f[2] != "0x2" {
			continue
		}
		addr, err := netip.ParseAddr(f[0])
		mac, e := net.ParseMAC(f[3])
		if err != nil || e != nil || !addr.Is4() || !addr.IsPrivate() || len(mac) != 6 || mac[0]&1 != 0 || mac.String() == "00:00:00:00:00:00" {
			continue
		}
		result = append(result, neighbor{addr.String(), mac.String()})
	}
	return result
}
func hook(table, chain, protocol, target string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	b, err := exec.CommandContext(ctx, "/opt/sbin/iptables", "-t", table, "-S").Output()
	if err != nil {
		return "unknown"
	}
	return classify(string(b), chain, protocol, target)
}
func classify(raw, chain, protocol, target string) string {
	linked, found := false, false
	for _, line := range strings.Split(raw, "\n") {
		if strings.HasPrefix(line, "-A PREROUTING ") && strings.HasSuffix(line, " -j "+chain) {
			linked = true
		}
		if strings.HasPrefix(line, "-A "+chain+" ") && strings.Contains(line, " -p "+protocol+" ") && strings.Contains(line+" ", " -j "+target+" ") {
			found = true
		}
	}
	if linked && found {
		return "detected"
	}
	return "absent"
}
func network() networkView {
	info := networkView{Forward: "unknown", TUN: "unknown"}
	arp, _ := os.ReadFile("/proc/net/arp")
	info.LAN = neighbors(string(arp))
	if v, e := os.ReadFile("/proc/sys/net/ipv4/ip_forward"); e == nil {
		info.Forward = strings.TrimSpace(string(v))
	}
	if st, e := os.Stat("/dev/net/tun"); e == nil && st.Mode()&os.ModeCharDevice != 0 {
		info.TUN = "present"
	}
	info.NAT = hook("nat", "AWGM-REDIRECT", "tcp", "REDIRECT")
	info.UDP = hook("mangle", "AWGM-TPROXY", "udp", "TPROXY")
	info.Trial = routeStatus()
	return info
}
