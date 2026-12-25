// Isolated CONNECT endpoint for the routing test. Never opens outbound sockets.
package main

import (
	"bufio"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"time"
)

func main() {
	if len(os.Args) == 3 && os.Args[2] == "xudp" {
		probe(os.Args[1])
		return
	}
	if len(os.Args) == 3 {
		d := net.Dialer{LocalAddr: &net.TCPAddr{IP: net.ParseIP("198.18.253.41")}, Timeout: 3 * time.Second}
		client := http.Client{Timeout: 4 * time.Second, Transport: &http.Transport{DialContext: d.DialContext}}
		res, err := client.Get("http://192.0.2.123:39772/check")
		if err != nil {
			fmt.Println("router TCP failed", err)
			return
		}
		defer res.Body.Close()
		body, _ := io.ReadAll(io.LimitReader(res.Body, 100))
		if string(body) == "SK-TUN-"+os.Args[1] {
			fmt.Println("PASS: router to Shoes TCP")
		}
		return
	}
	l, e := net.Listen("tcp4", "127.0.0.1:39771")
	if e != nil {
		panic(e)
	}
	defer l.Close()
	fmt.Println("responder ready")
	for {
		c, e := l.Accept()
		if e != nil {
			return
		}
		c.SetDeadline(time.Now().Add(5 * time.Second))
		r := bufio.NewReader(c)
		req, e := http.ReadRequest(r)
		if e == nil && req.Method == "CONNECT" && req.Host == "192.0.2.123:39772" {
			fmt.Println("CONNECT received")
			fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\n")
			get, e := http.ReadRequest(r)
			if e == nil && get.Method == "GET" && get.URL.Path == "/check" {
				body := "SK-TUN-" + os.Args[1]
				fmt.Fprintf(c, "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s", len(body), body)
				fmt.Println("response sent")
			}
		}
		c.Close()
	}
}

func probe(nonce string) {
	u, err := net.ListenPacket("udp4", "127.0.0.1:39776")
	if err != nil {
		panic(err)
	}
	defer u.Close()
	go func() {
		buf := make([]byte, 1500)
		for {
			n, peer, err := u.ReadFrom(buf)
			if err != nil {
				return
			}
			if string(buf[:n]) == "SK-UDP-"+nonce {
				u.WriteTo([]byte("SK-XUDP-"+nonce), peer)
				fmt.Println("UDP response sent")
			}
		}
	}()
	srv := http.Server{Addr: "127.0.0.1:39776", ReadTimeout: 4 * time.Second, WriteTimeout: 4 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.URL.Path != "/check" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "text/plain")
		fmt.Fprint(w, "SK-TUN-"+nonce)
	})}
	fmt.Println("VLESS test responder ready")
	if err = srv.ListenAndServe(); err != nil {
		panic(err)
	}
}
