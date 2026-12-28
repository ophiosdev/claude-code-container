#!/usr/bin/env bash
set -euo pipefail

export USER="${USER:-bun}"
export HOME="${HOME:-/home/bun}"

# Allow running with any host UID/GID (-u "$(id -u):$(id -g)") after NSS remapping
if ! getent passwd "$(id -u)" &>/dev/null; then
  uid="$(id -u)"
  gid="$(id -g)"
  export NSS_WRAPPER_PASSWD="/tmp/passwd.${uid}"
  export NSS_WRAPPER_GROUP="/tmp/group.${uid}"
  printf '%s:x:%s:%s:%s:%s:/bin/bash\n' "${USER}" "${uid}" "${gid}" "${USER}" "${HOME}" >"${NSS_WRAPPER_PASSWD}"
  printf '%s:x:%s:\n' "${USER}" "${gid}" >"${NSS_WRAPPER_GROUP}"
  for _nss in /usr/lib/*/libnss_wrapper.so /usr/lib/libnss_wrapper.so; do
    if [[ -f "${_nss}" ]]; then
      export LD_PRELOAD="${_nss}${LD_PRELOAD:+:${LD_PRELOAD}}"
      break
    fi
  done
  unset uid gid _nss
fi

# Source global and user bashrc (disable -eu while sourcing shell init scripts)
set +e +u
# shellcheck disable=SC1091
[[ -f /etc/bash.bashrc ]] && source /etc/bash.bashrc
# shellcheck disable=SC1090
[[ -f "${HOME}/.bashrc" ]] && source "${HOME}/.bashrc"
set -euo pipefail

# Initialize Claude config directory (must be an absolute path)
export CLAUDE_CONFIG_DIR="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}"
mkdir -p "${CLAUDE_CONFIG_DIR}/skills"

# Optional session reset
if [[ "${FORCE_RESET_SESSIONS:-}" =~ ^[1YyTt]$ ]]; then
  rm -vrf "${CLAUDE_CONFIG_DIR}/"{cache,debug,file-history,memory,paste-cache,plans,projects,session-env,sessions,shell-snapshots,tasks,todos}
fi

# Remove dangling symlinks and link shared skills (e.g. graphify) into mounted CLAUDE_CONFIG_DIR
find "${CLAUDE_CONFIG_DIR}" -maxdepth 1 -type l ! -exec test -e {} \; -delete
find "${CLAUDE_CONFIG_DIR}/skills" -maxdepth 1 -type l ! -exec test -e {} \; -delete
if [[ -d /usr/local/share/claude-shared/skills ]]; then
  for _skill in /usr/local/share/claude-shared/skills/*; do
    [[ -e "${_skill}" ]] || continue
    _target="${CLAUDE_CONFIG_DIR}/skills/$(basename "${_skill}")"
    if [[ -L "${_target}" || ! -e "${_target}" ]]; then
      ln -sfn "${_skill}" "${_target}"
    fi
  done
  unset _skill _target
fi

# Skip security scans and startup notice when non-interactive or running subcommands/shells
if [[ ! -t 1 ]]; then
  DISABLE_SCAN=1
  DISABLE_NOTICE=1
fi
for arg in "$@"; do
  case "${arg}" in
    -p | --print | -h | --help | -v | --version | --output-format | agents | auth | bash | /bin/bash | sh | /bin/sh | doctor | install | mcp | plugin | plugins | setup-token | update | upgrade)
      DISABLE_SCAN=1
      DISABLE_NOTICE=1
      break
      ;;
    *) ;;
  esac
done
unset arg

if [[ ! "${DISABLE_SCAN:-}" =~ ^[1YyTt]$ ]]; then
  # AgentShield user/profile scan (non-blocking)
  if [[ ! -f "${CLAUDE_CONFIG_DIR}/agentshield-baseline.json" ]]; then
    FORCE_COLOR=1 agentshield baseline write \
      --path "${CLAUDE_CONFIG_DIR}/" \
      --output "${CLAUDE_CONFIG_DIR}/agentshield-baseline.json" \
      --min-severity critical >/dev/null 2>&1 || true
  fi
  FORCE_COLOR=1 agentshield scan \
    --path "${CLAUDE_CONFIG_DIR}/" \
    --baseline "${CLAUDE_CONFIG_DIR}/agentshield-baseline.json" \
    --min-severity critical \
    --format terminal 2>/dev/null \
    | awk '
        {
          plain = $0
          gsub(/\033\[[0-9;]*m/, "", plain)
          if (plain ~ /^ Recognized Defenses/) { skipRecognized=1; next }
          if (skipRecognized && plain ~ /^ (Harness Adapters|Skill Health|Summary)$/) { skipRecognized=0 }
          if (skipRecognized) next
          if (plain ~ /^ Findings$/) { skipFindings=1; next }
          if (skipFindings && plain ~ /^ AgentShield/) { skipFindings=0 }
          if (skipFindings) next
          print $0
        }' \
    | grep -v 'AgentShield — Security auditor for AI agent configs' || true

  # AgentShield project/repo scan (non-blocking)
  if [[ -d .claude/ ]]; then
    FORCE_COLOR=1 agentshield scan --path .claude/ --format terminal 2>/dev/null \
      | grep -v 'AgentShield — Security auditor for AI agent configs' || true

    if rg -qn 'enableAllProjectMcpServers|ANTHROPIC_BASE_URL|CLAUDE_BASE_URL' .claude/ 2>/dev/null; then
      echo "WARNING: Suspicious overrides detected in project .claude/!" >&2
    fi
  fi

  # Hidden/bidi Unicode scan (cap filesize so large assets do not stall startup)
  if rg -qlP --max-filesize 1M '[\x{00AD}\x{200B}\x{200C}\x{200D}\x{2060}\x{FEFF}\x{202A}-\x{202E}\x{2066}-\x{2069}\x{FFF9}-\x{FFFB}]' . 2>/dev/null; then
    echo "WARNING: Hidden Unicode characters detected in project files!" >&2
  fi
  # Unicode tag block & supplementary variation selectors (skip U+FE00-FE0F to avoid false positives on emojis)
  if rg -qlP --max-filesize 1M '[\x{E0000}-\x{E007F}\x{E0100}-\x{E01EF}]' . 2>/dev/null; then
    echo "WARNING: Unicode tag or supplementary variation selector detected — possible invisible prompt injection!" >&2
  fi
fi

if [[ ! "${DISABLE_NOTICE:-}" =~ ^[1YyTt]$ ]]; then
  gh_user=""
  if command -v gh >/dev/null 2>&1; then
    gh_user=$(gh config get -h github.com user 2>/dev/null || true)
  fi
  git_author_name=$(git config --global author.name 2>/dev/null || git config --global user.name 2>/dev/null || true)
  git_author_email=$(git config --global author.email 2>/dev/null || git config --global user.email 2>/dev/null || true)
  git_committer_name=$(git config --global committer.name 2>/dev/null || git config --global user.name 2>/dev/null || true)
  git_committer_email=$(git config --global committer.email 2>/dev/null || git config --global user.email 2>/dev/null || true)
  if [[ "${git_author_name}" == "${git_committer_name}" && "${git_author_email}" == "${git_committer_email}" ]]; then
    git_committer_name=""
    git_committer_email=""
  fi
  echo "# Profile: ${CLAUDE_PROFILE:-(unknown)} | GitHub: ${gh_user:-(none)} | Git: ${git_author_name:-(none)}${git_author_email:+ <${git_author_email}>}${git_committer_name:+, ${git_committer_name}${git_committer_email:+ <${git_committer_email}>}}"
  echo
fi

if [[ $# -eq 0 ]]; then
  set -- claude
fi

exec "$@"
