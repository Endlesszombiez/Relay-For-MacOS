package main

import (
	"context"
	"fmt"
	"net"
	"os"
	"strings"
	"time"

	"relay.local/bridge/internal/tunnel"
)

func main() {
	if len(os.Args) == 2 && os.Args[1] == "health" {
		c, err := net.DialTimeout("tcp", "127.0.0.1:8443", time.Second)
		if err != nil {
			os.Exit(1)
		}
		c.Close()
		return
	}
	data, err := os.ReadFile("/run/secrets/relay_key")
	key, invalid := tunnel.ParseKey(strings.TrimSpace(string(data)))
	if err != nil || invalid != nil {
		fmt.Fprintln(os.Stderr, "Set relay_key to 32 random hex-encoded bytes")
		os.Exit(1)
	}
	l, err := net.Listen("tcp", ":8443")
	if err != nil {
		os.Exit(1)
	}
	if tunnel.Serve(context.Background(), l, key) != nil {
		os.Exit(1)
	}
}
