# shellcheck shell=bash
safeclaude() {
    local CLAUDE_VERSION
    CLAUDE_VERSION=$(npm view @anthropic-ai/claude-code version)

    local cwd host_uid host_gid image
    cwd=$(realpath "$PWD")
    host_uid=$(id -u)
    host_gid=$(id -g)
    image="ghcr.io/ophiosdev/claude-code:${CLAUDE_VERSION}"

    local -a mounts=("-v" "${cwd}:/work")
    if [ -f "$HOME/.claude.json" ]; then
        mounts+=("-v" "$HOME/.claude.json:/home/hostuser/.claude.json")
    fi
    if [ -d "$HOME/.claude" ]; then
        mounts+=("-v" "$HOME/.claude:/home/hostuser/.claude")
    fi
    if [ -f "$HOME/.gitconfig" ]; then
        mounts+=("-v" "$HOME/.gitconfig:/home/hostuser/.gitconfig:ro")
    fi

    local -a env_file=()
    if [ -f "${cwd}/.env" ]; then
        env_file=("--env-file" "${cwd}/.env")
    fi

    # Run directly as the host UID/GID and set HOME explicitly. This avoids
    # relying on the entrypoint's image-user lookup, which may select a
    # different account (for example, `bun`) and ignore /home/hostuser.
    docker run -it --rm \
        --user "${host_uid}:${host_gid}" \
        -e "HOME=/home/hostuser" \
        "${env_file[@]}" \
        "${mounts[@]}" \
        -w "/work" \
        "$image" \
        "$@"
}
