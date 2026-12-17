package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// fakeRestic puts a `restic` on PATH that records each invocation's argv
// (fields separated by \x1f, one invocation per line) and exits 0. It
// returns a function reading the recorded invocations.
func fakeRestic(t *testing.T) func() [][]string {
	t.Helper()
	dir := t.TempDir()
	log := filepath.Join(dir, "calls")
	script := "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\037' \"$a\"; done >> \"$FAKE_RESTIC_LOG\"\nprintf '\\n' >> \"$FAKE_RESTIC_LOG\"\n"
	if err := os.WriteFile(filepath.Join(dir, "restic"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("FAKE_RESTIC_LOG", log)
	return func() [][]string {
		b, err := os.ReadFile(log)
		if err != nil {
			t.Fatal(err)
		}
		var calls [][]string
		for _, line := range strings.Split(strings.TrimRight(string(b), "\n"), "\n") {
			calls = append(calls, strings.Split(strings.TrimSuffix(line, "\x1f"), "\x1f"))
		}
		return calls
	}
}

func baseEnv(t *testing.T) {
	t.Helper()
	t.Setenv("RESTIC_REPOSITORY", "rclone:")
	t.Setenv("RESTIC_PASSWORD", "test")
	t.Setenv("BACKUP_PATHS", "/data")
	t.Setenv("RESTIC_HOST", "h")
	t.Setenv("FORGET", "")
	t.Setenv("RESTIC_RCLONE_PROGRAM", "")
}

// subcommand returns the first argument that is not a global `-o` option.
func subcommand(call []string) string {
	for i := 0; i < len(call); i++ {
		if call[i] == "-o" {
			i++
			continue
		}
		return call[i]
	}
	return ""
}

func mustConfig(t *testing.T) config {
	t.Helper()
	c, err := loadConfig()
	if err != nil {
		t.Fatalf("loadConfig: %v", err)
	}
	return c
}

func TestForgetFalseSkipsForget(t *testing.T) {
	calls := fakeRestic(t)
	baseEnv(t)
	t.Setenv("FORGET", "false")

	if code := runJob(mustConfig(t)); code != 0 {
		t.Fatalf("runJob = %d, want 0", code)
	}
	for _, c := range calls() {
		if subcommand(c) == "forget" {
			t.Fatalf("forget ran with FORGET=false: %q", c)
		}
	}
}

func TestForgetDefaultRunsAfterBackup(t *testing.T) {
	calls := fakeRestic(t)
	baseEnv(t)

	if code := runJob(mustConfig(t)); code != 0 {
		t.Fatalf("runJob = %d, want 0", code)
	}
	got := calls()
	last := got[len(got)-1]
	want := []string{"forget", "--prune", "--keep-daily", "7", "--keep-weekly", "4", "--keep-monthly", "6"}
	if strings.Join(last, " ") != strings.Join(want, " ") {
		t.Fatalf("last call = %q, want %q", last, want)
	}
	if subcommand(got[len(got)-2]) != "backup" {
		t.Fatalf("forget did not follow backup: %q", got)
	}
}

func TestForgetInvalidIsAnError(t *testing.T) {
	baseEnv(t)
	t.Setenv("FORGET", "nope")

	_, err := loadConfig()
	if err == nil || !strings.Contains(err.Error(), "FORGET") {
		t.Fatalf("loadConfig error = %v, want one naming FORGET", err)
	}
}

func TestRcloneProgramOnEveryCommand(t *testing.T) {
	calls := fakeRestic(t)
	baseEnv(t)
	t.Setenv("RESTIC_RCLONE_PROGRAM", "ssh -p 23 -i /k u@h")

	runJob(mustConfig(t))
	got := calls()
	if len(got) < 4 {
		t.Fatalf("want unlock, cat, backup, forget; got %q", got)
	}
	for _, c := range got {
		if len(c) < 2 || c[0] != "-o" || c[1] != "rclone.program=ssh -p 23 -i /k u@h" {
			t.Fatalf("call without the rclone program option: %q", c)
		}
	}
}

func TestRcloneProgramUnsetAddsNothing(t *testing.T) {
	calls := fakeRestic(t)
	baseEnv(t)

	runJob(mustConfig(t))
	for _, c := range calls() {
		for _, a := range c {
			if a == "-o" {
				t.Fatalf("unexpected -o: %q", c)
			}
		}
	}
}
