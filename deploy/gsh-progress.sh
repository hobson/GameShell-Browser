#!/usr/bin/env bash
#
# gsh-progress.sh — persist ONE number per player: the mission they are on.
#
# Used by gsh-session.sh (load before a session, save after `exit`) and by
# gsh-janitor.sh (save before reaping a session whose tab was closed).
#
#     gsh-progress.sh key  EMAIL          -> the player's key, or nothing if EMAIL is not an address
#     gsh-progress.sh load KEY            -> their saved mission number, or nothing
#     gsh-progress.sh save CONTAINER KEY  -> read the mission from the container, store it
#
# What is stored, and nothing else: "<mission number>\n" in $GSH_PROGRESS_DIR/<key>,
# where <key> is the first 32 hex digits of sha256(lower-cased email). No email,
# no working directory, no files from the game world, no history.
#
# The container is untrusted (the player owns every file in it), so a save:
#   - copies only .config/missions.log out with `docker cp` (a symlink is copied
#     as a link, never followed), under a timeout, reading at most
#     GSH_PROGRESS_MAX_READ bytes of the stream however large the player made it;
#   - computes the mission number on the HOST, with the same rule as the game's
#     own scripts/_gsh_pcm, and accepts only 1..GSH_PROGRESS_MAX_MISSION;
#   - writes 4 bytes at most, atomically, and refuses a NEW key once the
#     directory holds GSH_PROGRESS_MAX_FILES players.
# Nothing is ever executed inside the container.

set -uo pipefail
umask 077

DIR="${GSH_PROGRESS_DIR:-/var/lib/gameshell/progress}"
MAX_READ="${GSH_PROGRESS_MAX_READ:-262144}"      # bytes of the tar stream read, at most
MAX_MISSION="${GSH_PROGRESS_MAX_MISSION:-999}"
MAX_FILES="${GSH_PROGRESS_MAX_FILES:-2000}"
TIMEOUT="${GSH_PROGRESS_TIMEOUT:-10}"
LOG_IN_CONTAINER=/home/gsh-user/gameshell/.config/missions.log

valid_mission() {
    [[ "$1" =~ ^[0-9]{1,3}$ ]] && (( 10#$1 >= 1 && 10#$1 <= MAX_MISSION ))
}

cmd_key() {
    local email="${1:-}"
    email="${email,,}"
    # A plain address, nothing else: ttyd fills TTYD_USER from a header nginx sets.
    [[ ${#email} -le 254 && "$email" =~ ^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$ ]] || return 1
    printf '%s' "$email" | sha256sum | cut -c1-32
}

valid_key() {
    [[ "${1:-}" =~ ^[0-9a-f]{32}$ ]]
}

cmd_load() {
    local key="${1:-}" n
    valid_key "$key" || return 1
    [ -f "$DIR/$key" ] || return 0
    n="$(head -c 8 "$DIR/$key" | tr -d '\n')"
    valid_mission "$n" && printf '%d\n' "$((10#$n))"
}

cmd_save() {
    local name="${1:-}" key="${2:-}" n tmp
    valid_key "$key" || return 1
    [[ "$name" =~ ^gsh-[A-Za-z0-9_-]+$ ]] || return 1

    n="$(timeout "$TIMEOUT" docker cp "$name:$LOG_IN_CONTAINER" - 2>/dev/null \
            | head -c "$MAX_READ" \
            | tar -xO 2>/dev/null \
            | head -c "$MAX_READ" \
            | LC_ALL=C awk '/^#/ {next} $2=="START" {m=$1} $2=="CHECK_OK" {m=$1+1} END {print m}')"
    valid_mission "$n" || return 0     # nothing usable: keep what was saved before

    mkdir -p "$DIR"
    if [ ! -e "$DIR/$key" ]; then
        local count
        count="$(find "$DIR" -maxdepth 1 -type f ! -name '.*' | head -n "$((MAX_FILES + 1))" | wc -l)"
        if (( count >= MAX_FILES )); then
            echo "[progress] not saving a new player: $DIR already holds $MAX_FILES" >&2
            return 1
        fi
    fi
    tmp="$(mktemp "$DIR/.tmp.XXXXXX")" || return 1
    printf '%d\n' "$((10#$n))" > "$tmp" && mv -f "$tmp" "$DIR/$key"
}

case "${1:-}" in
    key)  shift; cmd_key "$@" ;;
    load) shift; cmd_load "$@" ;;
    save) shift; cmd_save "$@" ;;
    *)    echo "usage: $(basename "$0") key EMAIL | load KEY | save CONTAINER KEY" >&2; exit 2 ;;
esac
