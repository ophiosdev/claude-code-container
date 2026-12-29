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

# Base OS packages, ripgrep, nss_wrapper (arbitrary UID support), fonts for moli, git-lfs for skills-cli
# hadolint ignore=DL3008
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
         ca-certificates \
         curl \
         fonts-dejavu-core \
         git \
         git-lfs \
         jq \
         less \
         libfontconfig1 \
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
ARG AGENTSHIELD_VERSION="latest"
RUN --mount=type=cache,target=/usr/local/bun/install/cache \
    mkdir -p "${BUN_INSTALL}" \
    && bun install -g "ecc-agentshield@${AGENTSHIELD_VERSION}" \
    && chmod -R a+rX "${BUN_INSTALL}" \
    && agentshield --version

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

# RTK (Rust Token Killer), moli (headless browser), anydoc (documents to Markdown) and skills-cli,
# with the skills for moli and anydoc
ARG RTK_VERSION="latest"
ARG MOLI_VERSION="latest"
ARG ANYDOC_VERSION="latest"
ARG SKILLS_CLI_VERSION="latest"
RUN --mount=type=cache,target=/usr/local/bun/install/cache <<'FOE'
set -eu

arch="$(dpkg --print-architecture)"
case "${arch}" in
  amd64) cpu="x86_64"; rtk_target="x86_64-unknown-linux-musl" ;;
  arm64) cpu="aarch64"; rtk_target="aarch64-unknown-linux-gnu" ;;
  *) echo "Unsupported arch: ${arch}" >&2; exit 1 ;;
esac

# Prints the version without "v". Follows the redirect of releases/latest, because the GitHub API has a rate limit.
resolve_version() (
  version="$2"
  if [ "${version}" = "latest" ]; then
    version="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest")"
    case "${version}" in
      */releases/tag/*) version="${version##*/}" ;;
      *) echo "No latest release found for $1" >&2; exit 1 ;;
    esac
  fi
  echo "${version#v}"
)

RTK_VERSION="$(resolve_version rtk-ai/rtk "${RTK_VERSION}")"
MOLI_VERSION="$(resolve_version lexmount/moli "${MOLI_VERSION}")"
ANYDOC_VERSION="$(resolve_version firecrawl/anydoc "${ANYDOC_VERSION}")"
SKILLS_CLI_VERSION="$(resolve_version ophiosdev/skills-cli "${SKILLS_CLI_VERSION}")"

curl -fsSL "https://github.com/rtk-ai/rtk/releases/download/v${RTK_VERSION}/rtk-${rtk_target}.tar.gz" \
  | tar -xz -C /usr/local/bin --no-same-owner rtk
curl -fsSL "https://github.com/lexmount/moli/releases/download/v${MOLI_VERSION}/moli-${cpu}-unknown-linux-gnu.tar.gz" \
  | tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 --wildcards '*/moli'
curl -fsSL "https://github.com/ophiosdev/skills-cli/releases/download/v${SKILLS_CLI_VERSION}/skills-${SKILLS_CLI_VERSION}-${cpu}-unknown-linux-musl.tar.gz" \
  | tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 --wildcards '*/skills'
chmod 0755 /usr/local/bin/rtk /usr/local/bin/moli /usr/local/bin/skills
bun install -g "@firecrawl/anydoc@${ANYDOC_VERSION}"

skills_dir=/usr/local/share/claude-shared/skills
mkdir -p "${skills_dir}"
curl -fsSL "https://github.com/lexmount/moli/archive/refs/tags/v${MOLI_VERSION}.tar.gz" \
  | tar -xz -C "${skills_dir}" --no-same-owner --strip-components=2 --wildcards '*/skills/moli-webfetch' '*/skills/moli-websearch'
curl -fsSL "https://github.com/firecrawl/anydoc/archive/refs/tags/v${ANYDOC_VERSION}.tar.gz" \
  | tar -xz -C "${skills_dir}" --no-same-owner --strip-components=2 --wildcards '*/skills/convert-documents-to-markdown'

# The tools are part of the image, so the skills must not download them. Only warns if a new version changes the texts.
python3 - "${skills_dir}" <<'EOF'
import pathlib, re, sys

def patch(name, *rules):
    path = pathlib.Path(sys.argv[1], name, "SKILL.md")
    text = path.read_text()
    for pattern, replacement in rules:
        text, count = re.subn(pattern, replacement, text, flags=re.S)
        if count == 0:
            print(f"WARNING: {path}: pattern not found: {pattern}", file=sys.stderr)
    path.write_text(text)

patch("moli-webfetch", (r"1\. Resolve `moli`.*?\n2\. ", "1. `moli` is preinstalled. Do not install or upgrade it.\n2. "))
patch("moli-websearch", (r"1\. Check `moli --version`.*?\n2\. ", "1. `moli` is preinstalled. Do not install or upgrade it.\n2. "))
patch(
    "convert-documents-to-markdown",
    (r"It needs Node 20\+ and no install:", "It is preinstalled. Do not install or upgrade it:"),
    (r"npx -y @firecrawl/anydoc", "anydoc"),
)
EOF

chmod -R a+rX "${BUN_INSTALL}" /usr/local/share/claude-shared
rtk --version
moli --version
skills --version
anydoc --help >/dev/null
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
