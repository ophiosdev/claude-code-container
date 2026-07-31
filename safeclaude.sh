# shellcheck shell=bash
safeclaude() {
    local CLAUDE_VERSION
    CLAUDE_VERSION=$(npm view @anthropic-ai/claude-code version)

    local cwd
    cwd=$(realpath "$PWD")

    docker run -it --rm \
        -e "HOST_UID=$UID" \
        -e "HOST_GID=$(id -g)" \
        -v "$HOME/.claude.json:/home/hostuser/.claude.json" \
        -v "$HOME/.claude:/home/hostuser/.claude" \
        -v "$HOME/.gitconfig:/home/hostuser/.gitconfig:ro" \
        -v "${cwd}:/work" \
        -w "/work" \
        "ghcr.io/ophiosdev/claude-code:${CLAUDE_VERSION}" \
        "$@"
}
