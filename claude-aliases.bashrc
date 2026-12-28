#!/usr/bin/env bash
# Shell aliases for claude-code container (Bash and Zsh compatible)
#
# Configure before sourcing in ~/.bashrc or ~/.zshrc:
#   export CLAUDE_IMAGE="claude-code:local"
#   export CLAUDE_PROFILES="ccbox work"
#   source /path/to/claude-aliases.bashrc
#
# Usage:
#   <profile>      [<dir>...] [<docker-args>...] -- [<claude-args>...]
#   <profile>-yolo [<dir>...] [<docker-args>...] -- [<claude-args>...]
#   <profile>-sh   [<dir>...] [<docker-args>...] -- [<bash-args>...]

CLAUDE_IMAGE="${CLAUDE_IMAGE:-claude-code:local}"
CLAUDE_PROFILES="${CLAUDE_PROFILES:-ccbox}"
CLAUDE_BOX_CONFIG_DIR="${CLAUDE_BOX_CONFIG_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/claude-box}"

_claude_run() {
  local profile="$1" mode="$2"
  shift 2

  local vol_opts=":rslave"
  [[ "$(uname -s)" == "Darwin" ]] && vol_opts=""

  local tty_args=(-i)
  [[ -t 0 && -t 1 ]] && tty_args=(-it)

  local runtime_args=()
  if [[ ! "${DISABLE_GVISOR:-}" =~ ^[1YyTt]$ ]] \
    && docker info --format '{{range $k, $v := .Runtimes}}{{println $k}}{{end}}' 2>/dev/null | grep -qx 'runsc'; then
    runtime_args=(--runtime runsc)
  fi

  # Split args into dirs, docker-args, and agent/shell args
  local dirs=() docker_args=() claude_args=() phase="dirs" tok
  for tok in "$@"; do
    if [[ "${phase}" == "claude" ]]; then
      claude_args+=("${tok}")
    elif [[ "${tok}" == "--" ]]; then
      phase="claude"
    elif [[ "${phase}" == "dirs" && "${tok}" != -* ]]; then
      dirs+=("${tok}")
    else
      phase="docker"
      docker_args+=("${tok}")
    fi
  done
  [[ ${#dirs[@]} -eq 0 ]] && dirs=("${PWD}")

  # Resolve dirs to unique absolute host paths (mount 1:1, first dir is workdir)
  local dir abs_dir primary_dir="" seen_dirs="|" mount_args=()
  for dir in "${dirs[@]}"; do
    abs_dir="$(cd -- "${dir}" 2>/dev/null && pwd -P)" || {
      printf 'error: directory not found: %s\n' "${dir}" >&2
      return 1
    }
    [[ -z "${primary_dir}" ]] && primary_dir="${abs_dir}"
    if [[ "${seen_dirs}" != *"|${abs_dir}|"* ]]; then
      seen_dirs="${seen_dirs}${abs_dir}|"
      mount_args+=(-v "${abs_dir}:${abs_dir}${vol_opts}")
    fi
  done

  local profile_dir="${CLAUDE_BOX_CONFIG_DIR}/${profile}"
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

  # Load credentials without exposing values in docker CLI argv or passing empty vars
  local api_key="${ANTHROPIC_API_KEY:-}"
  if [[ -z "${api_key}" ]]; then
    if [[ -r "${CLAUDE_BOX_CONFIG_DIR}/${profile}.anthropic_api_key" ]]; then
      api_key="$(<"${CLAUDE_BOX_CONFIG_DIR}/${profile}.anthropic_api_key")"
    elif [[ -r "${profile_dir}/.anthropic_api_key.key" ]]; then
      api_key="$(<"${profile_dir}/.anthropic_api_key.key")"
    fi
  fi
  api_key="${api_key%$'\n'}"
  api_key="${api_key%$'\r'}"

  local oauth_token="${CLAUDE_CODE_OAUTH_TOKEN:-}"
  if [[ -z "${oauth_token}" ]]; then
    if [[ -r "${CLAUDE_BOX_CONFIG_DIR}/${profile}.claude_code_oauth_token" ]]; then
      oauth_token="$(<"${CLAUDE_BOX_CONFIG_DIR}/${profile}.claude_code_oauth_token")"
    elif [[ -r "${profile_dir}/.claude_code_oauth_token.key" ]]; then
      oauth_token="$(<"${profile_dir}/.claude_code_oauth_token.key")"
    fi
  fi
  oauth_token="${oauth_token%$'\n'}"
  oauth_token="${oauth_token%$'\r'}"

  local env_args=(-e "CLAUDE_PROFILE=${profile}")
  [[ -n "${FORCE_RESET_SESSIONS:-}" ]] && env_args+=(-e "FORCE_RESET_SESSIONS=${FORCE_RESET_SESSIONS}")
  local disable_scan="${DISABLE_SCAN:-${DISABLE_SECURITY_SCAN:-}}"
  [[ -n "${disable_scan}" ]] && env_args+=(-e "DISABLE_SCAN=${disable_scan}")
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

_claude_register_aliases() {
  local profile
  while IFS= read -r profile; do
    [[ -n "${profile}" ]] || continue
    mkdir -p "${CLAUDE_BOX_CONFIG_DIR}/${profile}"
    alias "${profile}=_claude_run ${profile} default"
    alias "${profile}-yolo=DISABLE_SCAN=1 _claude_run ${profile} yolo"
    alias "${profile}-sh=DISABLE_SCAN=1 DISABLE_NOTICE=1 _claude_run ${profile} shell"
  done <<< "$(printf '%s' "${CLAUDE_PROFILES}" | tr -s '[:space:]' '\n')"
}

_claude_register_aliases
unset -f _claude_register_aliases
