#!/usr/bin/env bash
# Shell aliases for claude-code container (Bash and Zsh compatible)
#
# Configure before sourcing in ~/.bashrc or ~/.zshrc:
#   export CLAUDE_IMAGE="claude-code:local"
#   export CLAUDE_PROFILES="claude-box work"
#   source /path/to/claude-aliases.bashrc
#
# Usage:
#   <profile>      [<dir>...] [<claude-args>...]
#   <profile>      [<dir>...] [<docker-args>...] -- [<claude-args>...]
#   <profile>-yolo   same, with --dangerously-skip-permissions
#   <profile>-sh     same, with bash instead of claude
#   claude-box-root  <container> [<command>...]   root shell (or command) in a running container
#
# Docker args need the "--" separator; without it, options go to claude (or bash).
#
# State directory, mounted as ~/.claude in the container:
#   claude-box (default)   ~/.config/claude-box (shared with "make run")
#   <profile>              ~/.config/claude-box-<profile>
#
# Credentials (optional), stored next to the state directory so they are not mounted:
#   <state-dir>.anthropic_api_key
#   <state-dir>.claude_code_oauth_token
# ANTHROPIC_API_KEY / CLAUDE_CODE_OAUTH_TOKEN from the host are used only if neither file has a value.

CLAUDE_IMAGE="${CLAUDE_IMAGE:-claude-code:local}"
CLAUDE_PROFILES="${CLAUDE_PROFILES:-claude-box}"
CLAUDE_BOX_CONFIG_DIR="${CLAUDE_BOX_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/claude-box}"

# Profiles are siblings, never nested, so no container can see another profile's state
_claude_profile_dir() {
  if [[ "$1" == "claude-box" ]]; then
    printf '%s\n' "${CLAUDE_BOX_CONFIG_DIR%/}"
  else
    printf '%s\n' "${CLAUDE_BOX_CONFIG_DIR%/}-$1"
  fi
}

_claude_run() {
  local profile="$1" mode="$2"
  shift 2

  local tty_args=(-i)
  [[ -t 0 && -t 1 ]] && tty_args=(-it)

  local runtime_args=()
  if [[ ! "${DISABLE_GVISOR:-}" =~ ^[1YyTt]$ ]] \
    && docker info --format '{{range $k, $v := .Runtimes}}{{println $k}}{{end}}' 2>/dev/null | grep -qx 'runsc'; then
    runtime_args=(--runtime runsc)
  fi

  # Split args into dirs, docker args (only when "--" is present), and claude/shell args
  local dirs=() docker_args=() claude_args=() phase="dirs" opts_phase="claude" tok
  for tok in "$@"; do
    [[ "${tok}" == "--" ]] && opts_phase="docker" && break
  done
  for tok in "$@"; do
    if [[ "${phase}" == "claude" ]]; then
      claude_args+=("${tok}")
    elif [[ "${tok}" == "--" ]]; then
      phase="claude"
    elif [[ "${phase}" == "dirs" && "${tok}" != -* ]]; then
      dirs+=("${tok}")
    elif [[ "${opts_phase}" == "docker" ]]; then
      phase="docker"
      docker_args+=("${tok}")
    else
      phase="claude"
      claude_args+=("${tok}")
    fi
  done
  [[ ${#dirs[@]} -eq 0 ]] && dirs=("${PWD}")

  # Resolve dirs to unique absolute host paths (mount 1:1, first dir is workdir)
  local home_dir
  home_dir="$(CDPATH='' cd -- "${HOME}" >/dev/null 2>&1 && pwd -P)"
  local dir abs_dir primary_dir="" seen_dirs="|" mount_args=()
  for dir in "${dirs[@]}"; do
    abs_dir="$(CDPATH='' cd -- "${dir}" >/dev/null 2>&1 && pwd -P)" || {
      printf 'error: directory not found: %s\n' "${dir}" >&2
      return 1
    }
    # Refuse the home directory and its parents: they expose SSH keys and all profile credentials
    if [[ "${home_dir}/" == "${abs_dir%/}/"* ]]; then
      printf 'error: refusing to mount %s (contains your home directory)\n' "${abs_dir}" >&2
      return 1
    fi
    [[ -z "${primary_dir}" ]] && primary_dir="${abs_dir}"
    if [[ "${seen_dirs}" != *"|${abs_dir}|"* ]]; then
      seen_dirs="${seen_dirs}${abs_dir}|"
      mount_args+=(-v "${abs_dir}:${abs_dir}")
    fi
  done

  local profile_dir
  profile_dir="$(_claude_profile_dir "${profile}")"
  mkdir -p "${profile_dir}"

  # Split optional DOCKER_EXTRA_ARGS / CLAUDE_EXTRA_ARGS safely in both Bash and Zsh
  local extra_docker_args=() extra_claude_args=()
  if [[ -n "${DOCKER_EXTRA_ARGS:-}" ]]; then
    if [[ -n "${ZSH_VERSION:-}" ]]; then
      IFS=' ' read -rA extra_docker_args <<< "${DOCKER_EXTRA_ARGS}"
    else
      IFS=' ' read -ra extra_docker_args <<< "${DOCKER_EXTRA_ARGS}"
    fi
  fi
  if [[ -n "${CLAUDE_EXTRA_ARGS:-}" ]]; then
    if [[ -n "${ZSH_VERSION:-}" ]]; then
      IFS=' ' read -rA extra_claude_args <<< "${CLAUDE_EXTRA_ARGS}"
    else
      IFS=' ' read -ra extra_claude_args <<< "${CLAUDE_EXTRA_ARGS}"
    fi
  fi

  # Load credentials without exposing values in docker CLI argv or passing empty vars.
  # Profile files win over host variables, so an exported key cannot override a profile's account.
  local api_key="" oauth_token=""
  [[ -r "${profile_dir}.anthropic_api_key" ]] && api_key="$(<"${profile_dir}.anthropic_api_key")"
  [[ -r "${profile_dir}.claude_code_oauth_token" ]] && oauth_token="$(<"${profile_dir}.claude_code_oauth_token")"
  api_key="${api_key%$'\r'}"
  oauth_token="${oauth_token%$'\r'}"
  if [[ -z "${api_key}" && -z "${oauth_token}" ]]; then
    api_key="${ANTHROPIC_API_KEY:-}"
    oauth_token="${CLAUDE_CODE_OAUTH_TOKEN:-}"
  fi

  local env_args=(-e "CLAUDE_PROFILE=${profile}")
  [[ -n "${FORCE_RESET_SESSIONS:-}" ]] && env_args+=(-e "FORCE_RESET_SESSIONS=${FORCE_RESET_SESSIONS}")
  local disable_scan="${DISABLE_SCAN:-${DISABLE_SECURITY_SCAN:-}}"
  [[ -n "${disable_scan}" ]] && env_args+=(-e "DISABLE_SCAN=${disable_scan}")
  [[ -n "${SCAN_PROMPT:-}" ]] && env_args+=(-e "SCAN_PROMPT=${SCAN_PROMPT}")
  [[ -n "${DISABLE_NOTICE:-}" ]] && env_args+=(-e "DISABLE_NOTICE=${DISABLE_NOTICE}")
  if [[ -n "${api_key}" ]]; then
    local -x ANTHROPIC_API_KEY="${api_key}"
    env_args+=(-e ANTHROPIC_API_KEY)
  fi
  if [[ -n "${oauth_token}" ]]; then
    local -x CLAUDE_CODE_OAUTH_TOKEN="${oauth_token}"
    env_args+=(-e CLAUDE_CODE_OAUTH_TOKEN)
  fi

  local cmd_args=()
  case "${mode}" in
    default)
      cmd_args=(claude ${extra_claude_args[@]+"${extra_claude_args[@]}"} ${claude_args[@]+"${claude_args[@]}"})
      ;;
    yolo)
      cmd_args=(claude --dangerously-skip-permissions ${extra_claude_args[@]+"${extra_claude_args[@]}"} ${claude_args[@]+"${claude_args[@]}"})
      ;;
    shell)
      cmd_args=(/bin/bash ${claude_args[@]+"${claude_args[@]}"})
      ;;
    *)
      printf 'error: unknown mode: %s\n' "${mode}" >&2
      return 1
      ;;
  esac

  docker run --rm \
    "${tty_args[@]}" \
    -u "$(id -u):$(id -g)" \
    -e HOME=/home/bun \
    "${env_args[@]}" \
    --cap-drop ALL \
    --security-opt no-new-privileges=true \
    ${runtime_args[@]+"${runtime_args[@]}"} \
    -v "${profile_dir}:/home/bun/.claude" \
    "${mount_args[@]}" \
    -w "${primary_dir}" \
    ${extra_docker_args[@]+"${extra_docker_args[@]}"} \
    ${docker_args[@]+"${docker_args[@]}"} \
    "${CLAUDE_IMAGE}" \
    "${cmd_args[@]}"
}

# Root access to a running container of any profile, e.g. to install packages.
# --privileged applies to this process only. HOME and --norc keep root from loading
# /home/bun/.bashrc, which Claude can write.
_claude_root() {
  if [[ $# -eq 0 || "$1" == -* ]]; then
    printf 'usage: claude-box-root <container> [<command>...]\n\nRunning containers:\n' >&2
    docker ps --format 'table {{.ID}}\t{{.Names}}\t{{.Image}}\t{{.RunningFor}}' >&2
    return 1
  fi
  local container="$1"
  shift
  [[ $# -eq 0 ]] && set -- bash --norc

  local tty_args=(-i)
  [[ -t 0 && -t 1 ]] && tty_args=(-it)
  docker exec "${tty_args[@]}" --privileged -u 0:0 -w / -e HOME=/root "${container}" "$@"
}

_claude_register_aliases() {
  local profile
  while IFS= read -r profile; do
    [[ -n "${profile}" ]] || continue
    mkdir -p "$(_claude_profile_dir "${profile}")"
    alias "${profile}=_claude_run ${profile} default"
    alias "${profile}-yolo=_claude_run ${profile} yolo"
    alias "${profile}-sh=DISABLE_SCAN=1 DISABLE_NOTICE=1 _claude_run ${profile} shell"
  done <<< "$(printf '%s' "${CLAUDE_PROFILES}" | tr -s '[:space:]' '\n')"
}

alias claude-box-root=_claude_root
_claude_register_aliases
unset -f _claude_register_aliases
