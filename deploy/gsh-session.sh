#!/usr/bin/env bash
#
# gsh-session.sh — launch one throwaway GameShell container per connection.
#
# Used as the command ttyd runs for each browser connection:
#     ttyd -W -s 9 ./deploy/gsh-session.sh
#
# The `-s 9` matters: ttyd's default kill signal (SIGHUP) is ignored by the
# docker CLI, so sessions never die. SIGKILL is the only one that lands.
#
# NOTE: this script only cleans up after a normal `exit`. On disconnect ttyd
# SIGKILLs its entire process group, so nothing after `docker run` runs, and
# killing the `docker run` client does NOT stop the container. That case is
# handled by deploy/gsh-janitor.sh, which runs outside ttyd entirely. Both must
# be running.

set -uo pipefail

IMAGE="${GSH_IMAGE:-gameshell}"

# Per-deployment session defaults -- read fresh on every connection, so the
# admin app (deploy/admin/) can change these and have it take effect on the
# very next session, with no rebuild or service restart. Missing file (a
# deployment that hasn't set this up) falls back to the defaults below,
# unchanged from this script's behaviour before config.env existed.
GSH_ENABLE_PYTHON=1
GSH_INDEX_FILE=default.idx
CONFIG_FILE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/config.env"
# shellcheck disable=SC1090
[ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"

# The name is the handle the janitor uses to find and reap this container.
# The `gsh-` prefix is load-bearing -- the janitor only ever touches `gsh-*`.
NAME="gsh-$$-${RANDOM}"

# Saved progress (deploy/gsh-progress.sh): one mission number per player, keyed
# by their email. TTYD_USER is set by ttyd from the auth-proxy header (gsh-serve.sh
# passes -H when GSH_AUTH_HEADER is set; nginx fills it from the login gate and
# overwrites anything the browser sent). No header, no persistence: a plain game.
PROGRESS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gsh-progress.sh"
KEY="$("$PROGRESS" key "${TTYD_USER:-}" 2>/dev/null || true)"
RESUME=""
[ -n "$KEY" ] && RESUME="$("$PROGRESS" load "$KEY" 2>/dev/null || true)"

# No `exec` and no `--rm`: when the player types `exit`, docker returns here and
# the progress is read out of the stopped container before it is removed. When
# the tab is closed instead, ttyd SIGKILLs this script and gsh-janitor.sh does
# the same save from the `gsh.progress` label before reaping the container.
# The trailing GSH_INDEX_FILE arg is forwarded by gameshell.sh straight into
# start.sh, which already accepts an index-file path positionally.
docker run -it \
    --name "$NAME" \
    --label "gsh.progress=${KEY}" \
    --memory 256m \
    --cpus 0.5 \
    --network none \
    --pids-limit 128 \
    -e "GSH_ENABLE_PYTHON=${GSH_ENABLE_PYTHON}" \
    -e "GSH_RESUME_MISSION=${RESUME}" \
    "$IMAGE" ${GSH_INDEX_FILE:+"$GSH_INDEX_FILE"}
STATUS=$?

[ -n "$KEY" ] && "$PROGRESS" save "$NAME" "$KEY"
docker rm -f "$NAME" >/dev/null 2>&1
exit "$STATUS"
