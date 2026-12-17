# BUG-018: restic image stopped building at restic 0.20.0

**Status:** fixed
**Severity:** P2
**Found:** 2026-12-17
**Epic:** restic-backup

## Symptom

The `restic-backup image` workflow has failed on every push since #221
(2026-11-28, Renovate's bump to restic v0.20.0):

```text
github.com/restic/restic@v0.20.0 requires go >= 1.26.10 (running go 1.25.14; GOTOOLCHAIN=local)
```

No image was published after `362ce3d`, so every pinned digest still runs
the restic before 0.20.0, and the wrapper change for append-only keys
(`specs/plans/home-network-4-restic-wrapper-forget.md`) could not ship.

## Cause

`GO_IMAGE` pins `golang:1.25-alpine` by digest; Renovate bumped
`resticVersion` without the Go floor it needs, and the failing run was on
`main` after merge (the workflow runs on push only).

## Fix

`GO_IMAGE` → `golang:1.26-alpine` (Go 1.26.12), pinned by digest. A local
`podman build images/restic-backup` passes.
