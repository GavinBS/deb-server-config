#!/bin/bash
# Run from switch after deploying Yazi configuration.
set -euo pipefail
[[ $# -eq 0 ]] || { printf 'Usage: sync-yazi-plugins.sh\n' >&2; exit 2; }

workspace_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$workspace_root/scripts/lib/platform.sh"
source "$workspace_root/scripts/lib/stow-links.sh"
require_linux_host
load_debian_ubuntu_release
require_non_root_user
HOME=$(cd -- "$HOME" && pwd -P)
config_root="${HOME:?HOME is required}/.config"
config_dir="$config_root/yazi"
manifest="$config_dir/package.toml"
source_file="$workspace_root/dotfiles/yazi/.config/yazi/package.toml"
ya_bin=$(command -v ya) || { printf 'Yazi companion command ya is missing from PATH.\n' >&2; exit 1; }

verify_yazi_manifest() {
  if [[ -L $config_root || -L $config_dir || ! -L $manifest ||
        ! -f $source_file || -L $source_file || ! $manifest -ef $source_file ]] ||
     ! resolve_link "$manifest" || [[ $normalized_link != "$source_file" ]]; then
    printf 'Expected the managed Yazi manifest link at %s -> %s.\n' "$manifest" "$source_file" >&2
    exit 1
  fi
}

# Condense known ya and Git progress messages. Report each package when it prints Done!
compact_yazi_output() {
  awk '
    function unfinished() {
      if (pkg != "") print "  Completion unconfirmed  " pkg >> "/dev/stderr"
    }
    /^[[:space:]]*$/ { next }
    /^[[:space:]]*(Fetching|Upgrading|Deploying) package `[^`]+`[[:space:]]*$/ {
      split($0, parts, "`")
      if (parts[2] != pkg) {
        unfinished()
        pkg = parts[2]
        rev = ""
      }
      next
    }
    pkg != "" && /^HEAD is now at [[:xdigit:]]+([[:space:]]|$)/ { rev = $5; next }
    pkg != "" && /^Previous HEAD position was [[:xdigit:]]+([[:space:]]|$)/ { next }
    pkg != "" && /^Cloning into .+\.\.\.$/ { next }
    pkg != "" && /^From [^[:space:]]+[[:space:]]*$/ { next }
    pkg != "" && /^   [[:xdigit:]]+\.\.[[:xdigit:]]+[[:space:]]+[^[:space:]]+[[:space:]]+-> [^[:space:]]+$/ { next }
    pkg != "" && /^Done![[:space:]]*$/ {
      print "  " pkg (rev == "" ? "" : "  " rev)
      fflush()
      pkg = ""
      next
    }
    { print >> "/dev/stderr"; fflush("/dev/stderr") }
    END { unfinished() }
  '
}

# Use the Stow-managed config directory. ya writes the manifest back to the repository through its link.
export YAZI_CONFIG_HOME="$config_dir"
verify_yazi_manifest
packages=$(NO_COLOR=1 "$ya_bin" pkg list) || exit "$?"
actions=(upgrade)
# upgrade installs missing unpinned plugins and skips entries pinned with =.
if [[ $packages == *' (='* ]] || grep -Eq '^[[:space:]]*rev[[:space:]]*=[[:space:]]*"=' "$manifest"; then
  actions=(install upgrade)
fi
for action in "${actions[@]}"; do
  verify_yazi_manifest
  printf '==> ya pkg %s\n' "$action"
  NO_COLOR=1 "$ya_bin" pkg "$action" 2>&1 | compact_yazi_output
  verify_yazi_manifest
done
