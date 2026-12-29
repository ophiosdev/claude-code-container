# syntax=docker/dockerfile:1
ARG BUN_VERSION="latest"

FROM oven/bun:${BUN_VERSION}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# hadolint ignore=DL3066
USER root

ENV DEBIAN_FRONTEND="noninteractive" \
    TZ="Etc/UTC" \
    LANG="C.UTF-8" \
    LC_ALL="C.UTF-8" \
    BUN_INSTALL="/usr/local/bun" \
    BUN_INSTALL_BIN="/usr/local/bin"

ARG BUN_HOME="/home/bun"
ARG PYTHON_VERSION="3.12"
ENV PYTHON_DIR="/usr/local/share/python/${PYTHON_VERSION}"
ENV PATH="/usr/local/bun/bin:${PYTHON_DIR}/bin:${PATH}"

# Base OS packages, ripgrep, and nss_wrapper (arbitrary UID support)
# hadolint ignore=DL3008
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
         ca-certificates \
         curl \
         git \
         jq \
         less \
         libnss-wrapper \
         make \
         procps \
         ripgrep \
         tini \
         unzip

# Bun symlinks, npx wrapper, git safe.directory, and bash_profile.d bootstrap
# hadolint ignore=DL3059
RUN <<'FOE'
set -eu

ln -sf /usr/local/bin/bun /usr/local/bin/node
ln -sf /usr/local/bin/bun /usr/local/bin/npm
ln -sf /usr/local/bin/bun /usr/local/bin/yarn
ln -sf /usr/local/bin/bun /usr/local/bin/pnpm

# Bun only acts as a package runner when invoked as "bunx", so npx cannot be a symlink.
# Remove any existing npx first so we never write through a symlink into the bun binary.
rm -f /usr/local/bin/npx
cat > /usr/local/bin/npx <<'EOF'
#!/bin/sh
exec bunx "$@"
EOF
chmod 0755 /usr/local/bin/npx

usermod --shell /bin/bash bun
git config --system --add safe.directory '*'

{
  cat <<'HEADER'
if [ -d /etc/bash_profile.d ]; then
  shopt -s nullglob
  while IFS= read -r _script; do
    [ -f "$_script" ] && [ -r "$_script" ] && . "$_script"
  done < <(printf '%s\n' /etc/bash_profile.d/[0-9]* | sort -V)
  for _script in /etc/bash_profile.d/[!0-9]*; do
    [ -f "$_script" ] && [ -r "$_script" ] && . "$_script"
  done
  unset _script
  shopt -u nullglob
fi
HEADER
  cat /etc/bash.bashrc
} > /etc/bash.bashrc.new
mv /etc/bash.bashrc.new /etc/bash.bashrc

curl -fsSL https://mise.run | MISE_INSTALL_PATH=/usr/local/bin/mise sh
mkdir -p /etc/bash_profile.d
cat > /etc/bash_profile.d/mise <<-'EOF'
export PATH="/usr/local/bun/bin:${HOME}/.local/bin:${PATH}"
if [[ $- == *i* ]]; then
  eval "$(mise activate)"
else
  eval "$(mise hook-env -C "${HOME}" -s bash --force)"
fi
EOF
FOE

# Python
RUN mise install-into "python@${PYTHON_VERSION}" "${PYTHON_DIR}" \
    && rm -rf /root/.cache/mise /root/.local/share/mise

COPY --chmod=0644 <<'EOF' /etc/bash_profile.d/python
export PATH="${PATH}:${PYTHON_DIR}/bin"
EOF

# AgentShield (via Bun)
ARG AGENTSHIELD_VERSION="1.6.0"
RUN --mount=type=cache,target=/usr/local/bun/install/cache \
    mkdir -p "${BUN_INSTALL}" \
    && bun install -g "ecc-agentshield@${AGENTSHIELD_VERSION}" \
    && chmod -R a+rX "${BUN_INSTALL}" \
    && agentshield --version

# RTK (Rust Token Killer)
ARG RTK_VERSION="1.3.0"
RUN arch="$(dpkg --print-architecture)" \
    && case "${arch}" in \
         amd64) rtk_target="x86_64-unknown-linux-musl" ;; \
         arm64) rtk_target="aarch64-unknown-linux-gnu" ;; \
         *) echo "Unsupported arch: ${arch}" >&2; exit 1 ;; \
       esac \
    && curl -fsSL "https://github.com/rtk-ai/rtk/releases/download/v${RTK_VERSION}/rtk-${rtk_target}.tar.gz" \
       | tar -xz -C /usr/local/bin/ --no-same-owner rtk \
    && chmod 0755 /usr/local/bin/rtk \
    && rtk --version

# uv + graphify (CLI + staged /graphify skill without forcing CLAUDE.md edits)
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/
ARG GRAPHIFY_EXTRAS="[pdf,office,svg,openai,sql,postgres,terraform]"
RUN <<'FOE'
set -eu

uv pip install --system --no-cache "graphifyy${GRAPHIFY_EXTRAS}"

mkdir -p /tmp/graphify-stage/.claude /usr/local/share/claude-shared/skills
HOME=/tmp/graphify-stage graphify install
test -d /tmp/graphify-stage/.claude/skills/graphify
cp -R /tmp/graphify-stage/.claude/skills/graphify /usr/local/share/claude-shared/skills/graphify
rm -rf /tmp/graphify-stage /root/.cache/uv /root/.cache/pip
chmod -R a+rX "${PYTHON_DIR}" /usr/local/share/claude-shared
graphify --help >/dev/null
FOE

# Claude Code (native installer)
ARG CLAUDE_VERSION="latest"
RUN <<'FOE'
set -eu

curl -fsSL https://claude.ai/install.sh | bash -s -- "${CLAUDE_VERSION}"
cp -L /root/.local/bin/claude /usr/local/bin/claude
chmod 0755 /usr/local/bin/claude
rm -rf /root/.local /root/.claude /root/.claude.json
claude --version
FOE

# Managed settings: no bubblewrap sandbox, native RTK hook
# Create the directory first: COPY --chmod=0644 would also apply 0644 to parents it creates
RUN mkdir -p /etc/claude-code/managed-settings.d

COPY --chmod=0644 <<'EOF' /etc/claude-code/managed-settings.d/00-container.json
{
  "sandbox": {
    "enabled": false
  }
}
EOF

COPY --chmod=0644 <<'EOF' /etc/claude-code/managed-settings.d/10-rtk.json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "rtk hook claude"
          }
        ]
      }
    ]
  }
}
EOF

# The leading * in the Git rules is required: the RTK hook turns `git push` into `rtk git push`
COPY --chmod=0644 <<'EOF' /etc/claude-code/managed-settings.d/20-permissions.json
{
  "permissions": {
    "allow": ["Read", "Edit(./**)", "Edit(//tmp/**)"],
    "deny": [
      "Read(//**/*.env*)",
      "Read(~/.claude/.credentials.json)",
      "Read(~/.claude/.claude.json)",
      "Edit(//**/.git/**)",
      "Bash(*git *push*)",
      "Bash(*git *add*)",
      "Bash(*git *reset*)"
    ]
  }
}
EOF

# Bun home layout; world-writable so an arbitrary UID (-u) also works without mounts
RUN <<'FOE'
set -eu

mkdir -p "${BUN_HOME}/.claude/skills" "${BUN_HOME}/.config" /work
ln -fsr "${BUN_HOME}/.claude/.claude.json" "${BUN_HOME}/.claude.json"
ln -fsr "${BUN_HOME}/.claude/.claude.json.backup" "${BUN_HOME}/.claude.json.backup"
ln -fsr "${BUN_HOME}/.claude/.bashrc" "${BUN_HOME}/.bashrc"
ln -fsr "${BUN_HOME}/.claude/.gitconfig" "${BUN_HOME}/.gitconfig"
chown -R bun:bun "${BUN_HOME}" /work
chmod 0777 \
  "${BUN_HOME}" \
  "${BUN_HOME}/.claude" \
  "${BUN_HOME}/.claude/skills" \
  "${BUN_HOME}/.config" \
  /work
FOE

COPY --chmod=0755 scripts/entrypoint.sh /usr/local/bin/entrypoint.sh

# hadolint ignore=DL3066
USER bun:bun
ENV USER="bun" \
    HOME="${BUN_HOME}" \
    BUN_INSTALL_CACHE_DIR="${BUN_HOME}/.cache/bun" \
    BASH_ENV="/etc/bash.bashrc" \
    SHELL="/bin/bash" \
    TERM="xterm-256color" \
    RTK_TELEMETRY_DISABLED="1" \
    USE_BUILTIN_RIPGREP="0" \
    DISABLE_TELEMETRY="1" \
    DISABLE_ERROR_REPORTING="1" \
    DISABLE_AUTOUPDATER="1" \
    DISABLE_UPDATES="1"

WORKDIR /work
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["claude"]
