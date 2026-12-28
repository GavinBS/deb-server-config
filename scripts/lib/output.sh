#!/usr/bin/env bash
# Color terminal messages by status. Use plain text for redirects, NO_COLOR, or dumb terminals.
linux_message() {
  local level=$1 format=$2 color=''
  shift 2
  if [[ -t 1 && ${TERM:-} != dumb && -z ${NO_COLOR:-} ]]; then
    case "$level" in
      info) color=34 ;;
      success) color=32 ;;
      warning) color=33 ;;
      error) color=31 ;;
    esac
  fi
  [[ -z $color ]] || printf '\033[1;%sm' "$color"
  # shellcheck disable=SC2059
  printf "$format" "$@"
  [[ -z $color ]] || printf '\033[0m'
  printf '\n'
}
