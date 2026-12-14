// relay-guest owns one disposable browser launch. It runs independently of the
// demo transport so it can clean up after Chrome even if Relay has quit.
package main

import (
	"os"
	"os/exec"
)

const (
	chrome      = "/Applications/Google Chrome.app"
	binary      = chrome + "/Contents/MacOS/Google Chrome"
	requirement = `identifier "com.google.Chrome" and anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV"`
	messages    = "https://messages.google.com/web/"

	unavailable   = 10
	launchFailed  = 11
	cleanupFailed = 12
	badArguments  = 13
)

func main() {
	os.Exit(run(os.Args[1:], verifyChrome, launchChrome))
}

func verifyChrome() bool {
	return exec.Command("/usr/bin/codesign", "--verify", "-R="+requirement, chrome).Run() == nil
}

func launchChrome(args ...string) error {
	// The browser gets no pipes, debugger, callback, extension or shell.
	cmd := exec.Command(binary, args...)
	cmd.Dir = "/"
	return cmd.Run()
}

func run(args []string, verify func() bool, launch func(...string) error) (status int) {
	if len(args) != 1 || (args[0] != "--check" && args[0] != "--open") {
		return badArguments
	}
	if !verify() {
		return unavailable
	}
	if args[0] == "--check" {
		return 0
	}

	// Never reuse a running Guest session or a regular browser profile.
	dir, err := os.MkdirTemp("", "RelayGuest-")
	if err != nil {
		return launchFailed
	}
	defer func() {
		if os.RemoveAll(dir) != nil {
			status = cleanupFailed
		}
	}()
	err = launch("--guest", "--user-data-dir="+dir, "--no-first-run",
		"--no-default-browser-check", "--new-window", messages)
	if err != nil {
		return launchFailed
	}
	return 0
}
