#!/bin/bash
# Share Linuxbrew setup and installation between the standalone command and switch.
set -euo pipefail
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$repo_dir/scripts/lib/platform.sh"
source "$repo_dir/scripts/lib/output.sh"
brew_manifest="$repo_dir/brewfile"

check_brew_snapshot() {
  if [[ ! -f $brew_manifest || -L $brew_manifest || ! -f $1 || -L $1 ]] ||
     ! cmp -s "$brew_manifest" "$1"; then
    linux_message error 'The brewfile changed or its snapshot could not be verified. Inspect both before retrying.' >&2
    return 1
  fi
}

find_brew() {
  brew_bin=${LINUX_CONFIG_BREW_BIN:-/home/linuxbrew/.linuxbrew/bin/brew}
  if [[ ! -x $brew_bin && -z ${LINUX_CONFIG_BREW_BIN:-} ]]; then
    brew_bin=$(command -v brew || true)
  fi
  [[ -f $brew_bin && -x $brew_bin ]]
}

prepare_homebrew() {
  local installer environment
  stage='setting up Linuxbrew'
  command -v curl >/dev/null && command -v git >/dev/null || {
    linux_message error 'curl and git are required. Set up the APT prerequisites first.' >&2; return 1;
  }
  if ! find_brew; then
    linux_message info 'Running the official interactive Homebrew installer. It may request sudo authentication.'
    installer=$(curl -fsSL --proto '=https' https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)
    /bin/bash -c "$installer"
    find_brew || { linux_message error 'Could not find brew after installation.' >&2; return 1; }
  fi
  environment=$("$brew_bin" shellenv)
  eval "$environment"
  linux_message success 'Linuxbrew is ready at %s' "$brew_bin"
}

install_brew_packages() {
  local manifest=${1:-$brew_manifest}
  stage='updating Linuxbrew indexes'
  "$brew_bin" update --verbose
  stage='upgrading Linuxbrew packages'
  "$brew_bin" upgrade
  stage='installing missing brewfile packages'
  if [[ $# -gt 0 ]]; then check_brew_snapshot "$manifest"; fi
  "$brew_bin" bundle install --file="$manifest" --no-upgrade --verbose
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  require_linux_host
  load_debian_ubuntu_release
  require_non_root_user
  if [[ $# == 0 ]]; then
    read_brewfile_names "$brew_manifest"
    prepare_homebrew
    install_brew_packages
    exit 0
  fi
  case "$#-$1" in
    1-list|1-update|1-upgrade|1-install) ;;
    *) printf 'Usage: linux brew [list|update|upgrade|install]\n' >&2; exit 2 ;;
  esac
  find_brew || { printf 'Install Linuxbrew first.\n' >&2; exit 1; }
  if [[ $1 == install ]]; then
    read_brewfile_names "$brew_manifest"
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_BUNDLE_NO_UPGRADE=1
    exec "$brew_bin" bundle install --file="$brew_manifest" --no-upgrade --verbose
  fi
  exec "$brew_bin" "$1"
fi
