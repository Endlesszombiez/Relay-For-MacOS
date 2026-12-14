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

func serverKey(legacyPath string) (tunnel.Key, error) {
	if value, ok := os.LookupEnv("RELAY_KEY"); ok {
		return tunnel.ParseKey(value)
	}
	// Older Compose deployments may pull the new image with only a mounted secret.
	data, err := os.ReadFile(legacyPath)
	if err != nil {
		return tunnel.Key{}, err
	}
	return tunnel.ParseKey(strings.TrimSpace(string(data)))
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "health" {
		c, err := net.DialTimeout("tcp", "127.0.0.1:8443", time.Second)
		if err != nil {
			os.Exit(1)
		}
		c.Close()
		return
	}
	key, err := serverKey("/run/secrets/relay_key")
	if err != nil {
		fmt.Fprintln(os.Stderr, "Set RELAY_KEY to 64 random hexadecimal characters")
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
