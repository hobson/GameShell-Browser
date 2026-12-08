#!/bin/sh
#
# docker-entrypoint.sh — container ENTRYPOINT; conditionally hides python
# before handing off to the game.
#
# Runs as gsh-user (never root — see Dockerfile's USER directive), so it
# can only touch $HOME, not the real /usr/bin/python3. That's enough: it
# writes shim scripts into a directory prepended to PATH, ahead of the
# real interpreter, rather than removing anything from the image itself.
# This keeps the toggle a pure per-session decision (GSH_ENABLE_PYTHON is
# passed in by deploy/gsh-session.sh from deploy/config.env) with no image
# rebuild required to flip it.
#
# GSH_ENABLE_PYTHON unset or "1" (default) -> python/python3 untouched.
# GSH_ENABLE_PYTHON="0"                     -> both report "command not found".

set -eu

if [ "${GSH_ENABLE_PYTHON:-1}" = "0" ]
then
    SHIM_DIR="$HOME/.gsh-shims"
    mkdir -p "$SHIM_DIR"
    for bin in python python3
    do
        cat > "$SHIM_DIR/$bin" <<EOF
#!/bin/sh
echo "$bin: command not found" >&2
exit 127
EOF
        chmod +x "$SHIM_DIR/$bin"
    done
    PATH="$SHIM_DIR:$PATH"
    export PATH
fi

# Resume: GSH_RESUME_MISSION is the mission number deploy/gsh-progress.sh saved
# for this player (gsh-session.sh passes it; empty for a new player). Only the
# number survives between sessions -- the mission's own init.sh rebuilds the
# world and puts the player where that mission starts.
#
# How: a first, silent, non-interactive run records the treasures (the rewards
# that later missions build on, normally written when a mission is passed) of
# every mission before N, then `gsh goto N`. Going forward needs the admin
# password, which is GameShell's default ("gsh") because the archive is built
# without -p. That run exits through GameShell's own save, gameshell-save.sh,
# which the real session then continues with -C.
#
# -K keeps the game directory after `exit`, so the host can read the mission
# number out of .config/missions.log (gsh-progress.sh save).
RESUME=$(printf '%s' "${GSH_RESUME_MISSION:-}" | head -c 3)
case "$RESUME" in
    '' | *[!0-9]*) RESUME=1 ;;
esac
RESUME=$(echo "$RESUME" | sed 's/^0*//')
RESUME=${RESUME:-1}

if [ "$RESUME" -gt 1 ]
then
    # Clamp to the last mission that exists (a finished game saves last+1).
    printf 'gsh\n' | bash ./gameshell.sh -q -c "
        N=$RESUME
        while [ \"\$N\" -gt 1 ] && ! [ -d \"\$(missiondir \"\$N\" 2>/dev/null)\" ]; do N=\$((N - 1)); done
        i=1
        while [ \"\$i\" -lt \"\$N\" ]; do
            d=\$(missiondir \"\$i\")
            [ -f \"\$d/treasure.sh\" ] &&
                cat \"\$d/treasure.sh\" > \"\$GSH_CONFIG/treasure_\$(printf %04d \"\$i\")_\$(basename \"\$d\").sh\"
            i=\$((i + 1))
        done
        gsh goto \"\$N\"" "$@" >/dev/null 2>&1 || true

    if [ -f ./gameshell-save.sh ]
    then
        echo "Welcome back! Resuming your saved game."
        # No index argument: with -C start.sh ignores it and stops to say so.
        exec bash ./gameshell-save.sh -C -K
    fi
    echo "Could not restore your saved game; starting a new one." >&2
fi

exec bash ./gameshell.sh -K "$@"
