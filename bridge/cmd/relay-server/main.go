package main

import (
	"context"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"golang.org/x/net/netutil"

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
		c.SetReadDeadline(time.Now().Add(time.Second))
		var greeting tunnel.Key
		_, err = io.ReadFull(c, greeting[:])
		c.Close()
		if err != nil {
			os.Exit(1)
		}
		return
	}
	slog.SetDefault(slog.New(slog.NewTextHandler(os.Stderr, nil)))
	key, err := serverKey("/run/secrets/relay_key")
	if err != nil {
		slog.Error("Set RELAY_KEY to 64 random hexadecimal characters")
		os.Exit(1)
	}
	l, err := net.Listen("tcp", ":8443")
	if err != nil {
		slog.Error("listen_failed", "port", 8443, "error", err)
		os.Exit(1)
	}
	origin, err := net.Listen("tcp", ":8180")
	if err != nil {
		slog.Error("listen_failed", "port", 8180, "error", err)
		os.Exit(1)
	}
	ctx := context.Background()
	b := tunnel.NewBroker(key)
	httpServer := &http.Server{Handler: b.WebSocketHandler(ctx), ReadHeaderTimeout: 5 * time.Second,
		WriteTimeout: 10 * time.Second, IdleTimeout: 15 * time.Second, MaxHeaderBytes: 16384}
	failures := make(chan error, 2)
	go func() { failures <- httpServer.Serve(netutil.LimitListener(origin, 128)) }()
	go func() { failures <- b.ServeTCP(ctx, l) }()
	slog.Info("listening", "port", 8180, "protocol", "websocket", "path", "/relay")
	slog.Info("listening", "port", 8443, "protocol", "tcp")
	if err := <-failures; err != nil {
		slog.Error("accept_failed", "error", err)
		os.Exit(1)
	}
}
