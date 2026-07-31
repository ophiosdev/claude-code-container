FROM oven/bun:1.3-debian

ARG CLAUDE_VERSION
LABEL claude-code.version="${CLAUDE_VERSION}"

ENV DEBIAN_FRONTEND=noninteractive

# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    git \
    passwd \
    && rm -rf /var/lib/apt/lists/*

RUN bun install -g @anthropic-ai/claude-code@${CLAUDE_VERSION}

# bun global store lives under /root/.bun (mode 700), so non-root users get
# EACCES resolving the /usr/bin/claude symlink. Copy the real binary to
# world-executable locations and drop /root paths from PATH.
RUN BIN="$(command -v claude)" \
    && REAL="$(readlink -f "$BIN")" \
    && install -m 755 "$REAL" /usr/local/bin/claude \
    && install -m 755 "$REAL" /usr/bin/claude

ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# node/npm hard links => bun binary; npx symlink => bunx
RUN ln -f /usr/local/bin/bun /usr/local/bin/node \
    && ln -f /usr/local/bin/bun /usr/local/bin/npm \
    && ln -sf /usr/local/bin/bunx /usr/local/bin/npx

COPY scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
