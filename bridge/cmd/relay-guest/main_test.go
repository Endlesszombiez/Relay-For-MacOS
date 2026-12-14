package main

import (
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestNoImplicitBrowserLaunch(t *testing.T) {
	for _, tc := range []struct {
		args     []string
		verified bool
		want     int
	}{
		{nil, true, badArguments},
		{[]string{"--open", "https://example.org"}, true, badArguments},
		{[]string{"--check"}, true, 0},
		{[]string{"--check"}, false, unavailable},
		{[]string{"--open"}, false, unavailable},
	} {
		got := run(tc.args, func() bool { return tc.verified }, func(...string) error { t.Fatal("unexpected launch"); return nil })
		if got != tc.want {
			t.Errorf("got %d, want %d", got, tc.want)
		}
	}
}

func TestOnePrivateDirectoryPerLaunch(t *testing.T) {
	root := t.TempDir()
	t.Setenv("TMPDIR", root)
	neighbor := filepath.Join(root, "RelayGuest-neighbor")
	if err := os.Mkdir(neighbor, 0700); err != nil {
		t.Fatal(err)
	}
	var last string
	for _, want := range []int{0, launchFailed} {
		var dir string
		got := run([]string{"--open"}, func() bool { return true }, func(args ...string) error {
			if len(args) != 6 {
				t.Fatal("unexpected browser arguments")
			}
			dir = strings.TrimPrefix(args[1], "--user-data-dir=")
			if dir == last || filepath.Dir(dir) != root {
				t.Fatal("reused or misplaced session")
			}
			info, err := os.Stat(dir)
			if err != nil || info.Mode().Perm() != 0700 {
				t.Fatal("insecure temporary directory")
			}
			if !slices.Equal(args, []string{"--guest", "--user-data-dir=" + dir, "--no-first-run", "--no-default-browser-check", "--new-window", "https://messages.google.com/web/"}) {
				t.Fatal("unexpected browser destination or flags")
			}
			if err := os.Symlink(neighbor, filepath.Join(dir, "link")); err != nil {
				t.Fatal(err)
			}
			if want == launchFailed {
				return errors.New("synthetic failure")
			}
			return nil
		})
		if dir == "" || got != want {
			t.Fatal("incorrect launch state", got)
		}
		if _, err := os.Stat(dir); !os.IsNotExist(err) {
			t.Fatal("temporary directory left behind")
		}
		if _, err := os.Stat(neighbor); err != nil {
			t.Fatal("unexpected removal outside session")
		}
		last = dir
	}
}
