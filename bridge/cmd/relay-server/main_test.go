package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestServerKey(t *testing.T) {
	path := filepath.Join(t.TempDir(), "legacy")
	t.Setenv("RELAY_KEY", strings.Repeat("ab", 32))
	if key, err := serverKey(path); err != nil || key[0] != 0xab {
		t.Fatal("valid environment key requires no file")
	}
	if err := os.WriteFile(path, []byte(strings.Repeat("cd", 32)+"\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if key, err := serverKey(path); err != nil || key[0] != 0xab {
		t.Fatal("environment key must take precedence")
	}
	for _, invalid := range []string{"", "short", strings.Repeat("z", 64), strings.Repeat("aa", 33)} {
		t.Setenv("RELAY_KEY", invalid)
		if _, err := serverKey(path); err == nil {
			t.Fatal("invalid environment key must fail even with a legacy file")
		}
	}
	if err := os.Unsetenv("RELAY_KEY"); err != nil {
		t.Fatal(err)
	}
	if key, err := serverKey(path); err != nil || key[0] != 0xcd {
		t.Fatal("legacy deployment failed")
	}
	if _, err := serverKey(path + ".missing"); err == nil {
		t.Fatal("missing key accepted")
	}
}
