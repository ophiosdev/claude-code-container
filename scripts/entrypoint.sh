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
  # SCAN_PROMPT decides when to ask before starting: never | error | warn | always
  scan_prompt="${SCAN_PROMPT:-warn}"
  case "${scan_prompt}" in
    never | error | warn | always) ;;
    *)
      echo "WARNING: Unknown SCAN_PROMPT value '${scan_prompt}', using 'warn'. Use never, error, warn or always." >&2
      scan_prompt=warn
      ;;
  esac
  scan_errors=0
  scan_warnings=0
  scan_error() { echo "ERROR: $1" >&2; scan_errors=1; }
  scan_warn() { echo "WARNING: $1" >&2; scan_warnings=1; }
  write_baseline() {
    mkdir -p "$(dirname "$2")"
    agentshield baseline write --path "$1" --output "$2" --min-severity critical >/dev/null 2>&1 \
      || echo "WARNING: Could not save the AgentShield baseline $2" >&2
  }
  # Exit codes of "agentshield scan --gate": 0 no findings, 2 critical findings, 3 new findings since the baseline
  check_result() {
    case "$1:$3" in
      0:* | 2:known) ;;
      2:none | 3:*)
        scan_error "AgentShield found critical problems in the $2 that you have not accepted yet!"
        ;;
      *) scan_error "The AgentShield scan of the $2 failed!" ;;
    esac
  }

  # AgentShield user/profile scan. AgentShield has no exclude option, so scan a copy without
  # marketplace catalogs (plugins on offer, not installed), session data and credentials.
  # Use a copy, not symlinks: AgentShield does not search symlinked directories for plugins.
  scan_dir="$(mktemp -d)"
  tar -C "${CLAUDE_CONFIG_DIR}" \
    --exclude=./plugins/marketplaces --exclude=./.credentials.json --exclude=./history.jsonl \
    --exclude=./{backups,cache,debug,file-history,paste-cache,plans,projects,session-env,sessions,shell-snapshots,tasks,todos} \
    -cf - . 2>/dev/null | tar -C "${scan_dir}" -xf - 2>/dev/null \
    || scan_error "Could not copy the whole profile, the AgentShield scan is incomplete!"

  profile_baseline="${CLAUDE_CONFIG_DIR}/agentshield-baseline.json"
  baseline_state=none
  baseline_args=()
  if [[ -f "${profile_baseline}" ]]; then
    baseline_state=known
    baseline_args=(--baseline "${profile_baseline}" --gate)
  fi
  scan_rc=0
  scan_report="$(FORCE_COLOR=1 agentshield scan --path "${scan_dir}/" --min-severity critical --format terminal \
    ${baseline_args[@]+"${baseline_args[@]}"} 2>/dev/null)" || scan_rc=$?
  # With a baseline, the comparison lists the new findings, so hide the full list
  awk -v baseline="${baseline_state}" '
      {
        plain = $0
        gsub(/\033\[[0-9;]*m/, "", plain)
        if (plain ~ /^ +Recognized Defenses/) { skipRecognized=1; next }
        if (skipRecognized && plain ~ /^ +(Harness Adapters|Skill Health|Summary)$/) { skipRecognized=0 }
        if (skipRecognized) next
        if (baseline == "known" && plain ~ /^ +Findings$/) { skipFindings=1; next }
        if (skipFindings && plain ~ /^ +AgentShield/) { skipFindings=0 }
        if (skipFindings) next
        print $0
      }' <<<"${scan_report}" \
    | sed "s|${scan_dir}|${CLAUDE_CONFIG_DIR}|g" \
    | grep -v 'AgentShield — Security auditor for AI agent configs' || true
  check_result "${scan_rc}" profile "${baseline_state}"

  # AgentShield project/repo scan. Accepted findings are kept per project in the profile.
  project_baseline="${CLAUDE_CONFIG_DIR}/agentshield-projects/$(printf '%s' "${PWD}" | sha256sum | cut -c1-16).json"
  if [[ -d .claude/ ]]; then
    FORCE_COLOR=1 agentshield scan --path .claude/ --format terminal 2>/dev/null \
      | grep -v 'AgentShield — Security auditor for AI agent configs' || true
    baseline_state=none
    baseline_args=()
    if [[ -f "${project_baseline}" ]]; then
      baseline_state=known
      baseline_args=(--baseline "${project_baseline}" --gate)
    fi
    scan_rc=0
    agentshield scan --path .claude/ --min-severity critical \
      ${baseline_args[@]+"${baseline_args[@]}"} >/dev/null 2>&1 || scan_rc=$?
    check_result "${scan_rc}" "project's .claude directory" "${baseline_state}"

    if rg -qn 'enableAllProjectMcpServers|ANTHROPIC_BASE_URL|CLAUDE_BASE_URL' .claude/ 2>/dev/null; then
      scan_warn "Suspicious overrides detected in project .claude/!"
    fi
  fi

  # Hidden/bidi Unicode scan (cap filesize so large assets do not stall startup)
  if rg -qlP --max-filesize 1M '[\x{00AD}\x{200B}\x{200C}\x{200D}\x{2060}\x{FEFF}\x{202A}-\x{202E}\x{2066}-\x{2069}\x{FFF9}-\x{FFFB}]' . 2>/dev/null; then
    scan_warn "Hidden Unicode characters detected in project files!"
  fi
  # Unicode tag block & supplementary variation selectors (skip U+FE00-FE0F to avoid false positives on emojis)
  if rg -qlP --max-filesize 1M '[\x{E0000}-\x{E007F}\x{E0100}-\x{E01EF}]' . 2>/dev/null; then
    scan_warn "Unicode tag or supplementary variation selector detected, possible invisible prompt injection!"
  fi

  # Claude Code clears the screen, so stop here while the results are still visible
  if [[ -t 0 ]] && {
    [[ "${scan_prompt}" == always ]] \
      || { [[ "${scan_prompt}" == warn ]] && ((scan_errors || scan_warnings)); } \
      || { [[ "${scan_prompt}" == error ]] && ((scan_errors)); }
  }; then
    answer=""
    if ((scan_errors)); then
      read -r -p "Start anyway? [y] once, [a] accept these AgentShield findings for the future, [N] stop: " answer || answer=n
    elif ((scan_warnings)); then
      read -r -p "Start anyway? [y/N] " answer || answer=n
    else
      read -r -p "Start? [Y/n] " answer || answer=n
      answer="${answer:-y}"
    fi
    case "${answer}" in
      [Yy]*) ;;
      [Aa]*)
        write_baseline "${scan_dir}/" "${profile_baseline}"
        [[ -d .claude/ ]] && write_baseline .claude/ "${project_baseline}"
        ;;
      *)
        rm -rf "${scan_dir}"
        echo "Stopped. Nothing was started." >&2
        exit 1
        ;;
    esac
  fi
  # Without open problems, or if nobody is asked, the first scan becomes the baseline
  if [[ ! -f "${profile_baseline}" ]] && { ((!scan_errors)) || [[ "${scan_prompt}" == never ]]; }; then
    write_baseline "${scan_dir}/" "${profile_baseline}"
  fi
  rm -rf "${scan_dir}"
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
