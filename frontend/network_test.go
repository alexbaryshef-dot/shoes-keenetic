package main

import "testing"

func TestNetwork(t *testing.T) {
	raw := "192.168.1.2 0x1 0x2 02:00:00:00:00:01 * br0\n192.168.1.3 0x1 0x0 00:00:00:00:00:00 * br0\n10.0.0.2 0x1 0x2 02:00:00:00:00:02 * wg0"
	if len(neighbors(raw)) != 1 {
		t.Fatal("neighbor filter")
	}
	rules := "-A AWGM-REDIRECT -p tcp -j REDIRECT --to-ports 9000"
	if classify(rules, "AWGM-REDIRECT", "tcp", "REDIRECT") != "absent" {
		t.Fatal("unlinked chain")
	}
	if classify("-A PREROUTING -j AWGM-REDIRECT\n"+rules, "AWGM-REDIRECT", "tcp", "REDIRECT") != "detected" {
		t.Fatal("redirect")
	}
}
