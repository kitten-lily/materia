# restic wrapper: `FORGET` and `RESTIC_RCLONE_PROGRAM`

Source: kitten-lily/home-network `specs/storagebox.md` step 2 (task S2),
issue kitten-lily/home-network#4. Needed by home-network M3 T4 (bow's
host job) and storagebox step 3 (etcd on an append-only key).

## Why

Append-only writer keys (`rclone serve restic --stdio --append-only` as
an SSH forced command) refuse deletes. The wrapper always runs
`forget --prune` after a backup, so every run on such a key would report
failure. Pruning moves to a maintenance run with an unrestricted key
(storagebox D1). restic has no environment variable for the rclone
backend's program, so the wrapper has to pass it as `-o`.

## Behaviour

- `FORGET`: unset or empty means true (today's behaviour; Materia's own
  jobs and the etcd CronJob are unchanged until they opt in). `false`
  skips `forget --prune`; the run's result is the backup's. Any value
  `strconv.ParseBool` rejects stops the wrapper before any restic call
  or ping, with `FORGET must be true or false`.
- `RESTIC_RCLONE_PROGRAM`: when non-empty, every restic command (unlock,
  cat config, init, backup, forget) gets `-o rclone.program=<value>`
  before the subcommand, as one argument (restic splits it itself).
- Nothing else changes. Materia's pinned digest is left alone.

## Tests (wrapper/main_test.go, a fake `restic` on `PATH` logging its argv)

- W1 `FORGET=false`: no `forget` invocation; exit 0 when backup exits 0.
- W2 `FORGET` unset: `forget --prune --keep-daily 7 --keep-weekly 4
  --keep-monthly 6` runs after backup.
- W3 `FORGET=nope`: `loadConfig` returns an error naming `FORGET`.
- W4 `RESTIC_RCLONE_PROGRAM="ssh -p 23 -i /k u@h"`: every invocation
  starts with `-o`, `rclone.program=ssh -p 23 -i /k u@h`.
- W5 unset: no invocation carries `-o`.

`go vet` and `go test` run in the Dockerfile's builder stage, so every
image build (CI included) runs them. CI gains a gate: the fresh-repository
run with `FORGET=false` prints no `forget` output.

verify: `podman build images/restic-backup` (tests run in the build).

## After merge

CI pushes the image; its digest goes to home-network (storagebox S2 ticked
there, with the digest).
