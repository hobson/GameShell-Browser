#!/usr/bin/env bash
#
# gsh-janitor.sh — reap abandoned GameShell session containers.
#
# Run it alongside ttyd, in its own terminal (later: a systemd service):
#     ./deploy/gsh-janitor.sh
#
# Why this exists: when a student closes their browser tab, ttyd kills the
# `docker run` client -- but that does NOT stop the container, which would
# otherwise run forever. Cleanup can't live inside the session script either,
# because ttyd SIGKILLs its whole process group on disconnect. So the janitor
# runs completely outside ttyd's blast radius.
#
# How it decides a container is abandoned: if no `docker run` process on this
# machine still mentions the container's name, nobody is attached to it.
#
# SAFETY: only ever touches containers named `gsh-*`. Anything else on the
# machine (including the dreamy_lichterman personal save) is never matched.

set -uo pipefail

INTERVAL="${GSH_JANITOR_INTERVAL:-5}"
# An exited container is normally saved and removed by gsh-session.sh itself,
# within a second of `exit`; only one still here after this long is ours to reap.
EXITED_GRACE="${GSH_JANITOR_EXITED_GRACE:-30}"
PROGRESS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gsh-progress.sh"

echo "[janitor] watching gsh-* containers, checking every ${INTERVAL}s (Ctrl-C to stop)"

# Save the player's mission (if the session had a player), then remove it.
reap() {
    local name=$1 key
    key="$(docker inspect -f '{{index .Config.Labels "gsh.progress"}}' "$name" 2>/dev/null || true)"
    [ -n "$key" ] && "$PROGRESS" save "$name" "$key"
    docker rm -f "$name" >/dev/null 2>&1 || true
}

while true; do
    # --filter name=^gsh- is a regex anchored at the start, so only our
    # session containers are ever listed.
    while read -r name; do
        [ -z "$name" ] && continue

        # Is a `docker run` client still holding this container open?
        if pgrep -f "docker run.*${name}" >/dev/null 2>&1; then
            continue
        fi

        echo "[janitor] reaping abandoned session: ${name}"
        reap "$name"
    done < <(docker ps --format '{{.Names}}' --filter 'name=^gsh-')

    # Sessions no longer use --rm (the progress is read out after `exit`), so an
    # exited container whose session script was killed before its cleanup stays.
    now=$(date +%s)
    while read -r name; do
        [ -z "$name" ] && continue
        # A container is briefly `created` while `docker run` starts it.
        pgrep -f "docker run.*${name}" >/dev/null 2>&1 && continue
        finished="$(docker inspect -f '{{.State.FinishedAt}}' "$name" 2>/dev/null || true)"
        finished="$(date -d "$finished" +%s 2>/dev/null || echo 0)"
        (( now - finished < EXITED_GRACE )) && continue
        echo "[janitor] removing exited session: ${name}"
        reap "$name"
    done < <(docker ps -a --format '{{.Names}}' --filter 'name=^gsh-' --filter 'status=exited' --filter 'status=created' --filter 'status=dead')

    sleep "$INTERVAL"
done
