#!/bin/bash
# Run cleanup only after package installation, dotfile deployment, and plugin sync succeed.
set -euo pipefail
[[ $# == 0 ]] || { printf 'Usage: linux switch\n' >&2; exit 2; }
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$repo_dir/scripts/install-brew-packages.sh"
require_linux_host
load_debian_ubuntu_release
require_non_root_user
acquire_user_lock switch
export LINUX_CONFIG_LOCK_HELD=1
announce_target_user "$repo_dir"

stage='validating package manifests'
bundle_file=''
finish_switch() {
  local status=$?
  trap - EXIT INT TERM
  if [[ -n $bundle_file ]] && ! rm -f -- "$bundle_file"; then
    linux_message error 'Could not remove the temporary snapshot: %s' "$bundle_file" >&2
    status=1
  fi
  if [[ $status -ne 0 ]]; then
    linux_message error 'Stopped while %s (exit %s). Completed changes remain. Review the error before retrying.' "$stage" "$status" >&2
  fi
  exit "$status"
}
trap finish_switch EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
check_manifest_disjoint "$repo_dir/aptfile" "$brew_manifest"
bundle_file=$(mktemp "${TMPDIR:-/tmp}/linux-brewfile.XXXXXXXX")
cat "$brew_manifest" > "$bundle_file"
chmod 400 "$bundle_file"
check_manifest_disjoint "$repo_dir/aptfile" "$bundle_file"
check_brew_snapshot "$bundle_file"

stage='checking dotfiles and repairing relocated links'
/bin/bash "$repo_dir/scripts/stow-dotfiles.sh" --internal-relocate-only
stage='updating APT and installing system packages'
/bin/bash "$repo_dir/scripts/install-apt-packages.sh"
prepare_homebrew
install_brew_packages "$bundle_file"
stage='deploying dotfiles'
/bin/bash "$repo_dir/scripts/stow-dotfiles.sh"
stage='syncing Yazi plugins'
/bin/bash "$repo_dir/scripts/sync-yazi-plugins.sh"
stage='cleaning up Linuxbrew'
check_brew_snapshot "$bundle_file"
linux_message warning 'Removing unlisted formulae and casks. Zap may delete associated settings and data.'
"$brew_bin" bundle cleanup --file="$bundle_file" --force --formula --cask --zap
stage='verifying Linuxbrew cleanup in read-only mode'
"$brew_bin" bundle cleanup --file="$bundle_file" --formula --cask </dev/null
check_brew_snapshot "$bundle_file"
linux_message success 'Deployment complete. Linuxbrew cleanup verified.'
if command -v systemctl >/dev/null 2>&1 &&
   systemctl --user is-enabled rex.socket >/dev/null 2>&1 &&
   systemctl --user is-active rex.socket >/dev/null 2>&1; then
  linux_message success 'rex.socket is enabled and active.'
else
  linux_message warning 'rex.socket is disabled, inactive, or its status is unavailable. Run ./linux rex-install if you need Rex.'
fi
linux_message warning 'Review the near-root permissions before granting access with sudo kiri host-access "%s".' "$current_user_name"
linux_message info 'Set your identity with git config --file ~/.config/git/config. Start nvim to download plugins, sign in to Codex and OpenCode, and use chsh to change your login shell if needed.'
if [[ -e ${LINUX_CONFIG_APT_ROOT:-}/var/run/reboot-required ]]; then
  linux_message warning 'The system requires a reboot. Reboot manually when convenient.'
fi
