package main

import (
	"os"

	"relay.local/bridge/internal/protocol"
)

func main() {
	if protocol.Serve(os.Stdin, os.Stdout) != nil {
		os.Exit(1)
	}
}
