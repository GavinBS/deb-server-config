#!/bin/bash
# Install missing packages only. Skip full upgrades, deployment, and cleanup.
set -euo pipefail
[[ $# == 0 ]] || { printf 'Usage: linux install\n' >&2; exit 2; }
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$repo_dir/scripts/install-brew-packages.sh"
require_linux_host
load_debian_ubuntu_release
require_non_root_user
acquire_user_lock install
announce_target_user "$repo_dir"
check_manifest_disjoint "$repo_dir/aptfile" "$brew_manifest"
/bin/bash "$repo_dir/scripts/install-apt-packages.sh" --install-only
prepare_homebrew
LINUX_CONFIG_BREW_BIN="$brew_bin" /bin/bash "$repo_dir/scripts/install-brew-packages.sh" install
