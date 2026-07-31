#!/bin/bash
set -euo pipefail

export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1

WORK_DIR="."
CMD="claude"

# The image entrypoint already starts Claude Code. Accepting an explicit
# `claude` argument keeps `docker run IMAGE claude --help` intuitive, while
# `--work-dir` provides an unambiguous way to select another directory.
if [ "${1:-}" = "claude" ]; then
    shift
fi

if [ "${1:-}" = "--work-dir" ]; then
    if [ "$#" -lt 2 ]; then
        echo "ERROR: --work-dir requires a directory" >&2
        exit 2
    fi
    WORK_DIR="$2"
    shift 2
fi

remaining=("$@")

if [ -z "$WORK_DIR" ]; then
    echo "ERROR: working directory cannot be empty" >&2
    exit 2
fi

if [[ "$WORK_DIR" = /* ]]; then
    TARGET_DIR="$WORK_DIR"
else
    TARGET_DIR="$PWD/$WORK_DIR"
fi

if [ ! -d "$TARGET_DIR" ]; then
    echo "ERROR: working directory does not exist: $TARGET_DIR" >&2
    exit 1
fi

CMD="claude"

if [ -n "${HOST_UID:-}" ] && [ -n "${HOST_GID:-}" ]; then
    if [[ ! "$HOST_UID" =~ ^[0-9]+$ || ! "$HOST_GID" =~ ^[0-9]+$ ]]; then
        echo "ERROR: HOST_UID and HOST_GID must be numeric" >&2
        exit 2
    fi

    RUN_USER=$(getent passwd "$HOST_UID" | cut -d: -f1)

    if [ -z "$RUN_USER" ]; then
        RUN_USER=hostuser
        if ! getent group "$HOST_GID" >/dev/null; then
            groupadd -g "$HOST_GID" "hostgroup-${HOST_GID}"
        fi
        useradd -u "$HOST_UID" -g "$HOST_GID" -s /bin/bash -m -d "/home/${RUN_USER}" "$RUN_USER"
        getent passwd "$RUN_USER" >/dev/null
        export HOME="/home/${RUN_USER}"
    else
        if [ "$(getent passwd "$RUN_USER" | cut -d: -f4)" != "$HOST_GID" ]; then
            if ! getent group "$HOST_GID" >/dev/null; then
                groupadd -g "$HOST_GID" "hostgroup-${HOST_GID}"
            fi
            usermod -g "$HOST_GID" "$RUN_USER"
        fi
    fi

    cmd=$(printf '%q ' "$CMD" "${remaining[@]}")
    workdir=$(printf '%q' "$TARGET_DIR")
    exec su -p "$RUN_USER" -c "cd $workdir; export HOME=/home/${RUN_USER}; export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1; exec $cmd"
fi

cd "$TARGET_DIR"
exec "$CMD" "${remaining[@]}"
