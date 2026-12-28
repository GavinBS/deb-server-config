#!/bin/bash
# APT reuses the ownership check. Run this script directly to register the service.
set -euo pipefail
rex_bin=${LINUX_CONFIG_REX_BIN:-/usr/bin/rex}

# Check versions from / so the other rex cannot load a Rexfile from the calling directory.
rex_version() (cd / && "$rex_bin" version)

verify_rex() {
  local metadata owner version
  metadata=$(dpkg-query -W -f='${Status}\t${Section}\t${Maintainer}\t${Original-Maintainer}\t${Version}\n' rex) || return 1
  [[ $metadata == *"ok installed"$'\t'* && -f $rex_bin && -x $rex_bin ]] || return 1
  # Match the Perl section (including universe/perl) and distro maintainers to distinguish the distro package from Superlogical Rex.
  [[ $metadata != *Perl* ]] || return 1
  if grep -Eiq '(^|[^[:alnum:]])perl|debian|ubuntu' <<<"$metadata"; then
    return 1
  else
    # Continue only on a definite non-match. Stop on query errors.
    [[ $? == 1 ]] || return 1
  fi
  owner=$(dpkg -S /usr/bin/rex) || return 1
  [[ $owner =~ ^rex(:[a-z0-9]+)?:[[:space:]]/usr/bin/rex$ ]] || return 1
  version=$(rex_version 2>&1) || return 1
  case $version in *Perl*|*" perl"*|perl*|*'(R)?ex'*|*'(R)ex'*) return 1 ;; esac
  [[ -n $version && ( $metadata == *Superlogical* || $version == *Superlogical* ||
      $version =~ ^[Rr]ex[[:space:]]+(version[[:space:]]+)?v?[0-9]+\.[0-9]+ ) ]]
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  [[ $# == 0 || ( $# == 1 && $1 == --user ) ]] || { printf 'Usage: linux rex-install [--user]\n' >&2; exit 2; }
  repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
  source "$repo_dir/scripts/lib/platform.sh"
  require_linux_host
  load_debian_ubuntu_release
  require_non_root_user
  verify_rex || { printf 'Could not verify that /usr/bin/rex belongs to Superlogical Rex. Check for Perl rex or a package ownership conflict.\n' >&2; exit 1; }
  if [[ $# == 1 ]]; then
    printf 'Running in --user mode. Installing rex.socket for the current user only.\n'
  else
    printf 'Registering rex.socket with user systemd and enabling lingering where supported to keep it available after SSH logout.\n'
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    printf 'User systemd is unavailable. Check the login session or run rex server start manually.\n' >&2
    exit 1
  fi
  "$rex_bin" server install "$@"
  systemctl --user is-enabled rex.socket
  systemctl --user is-active rex.socket
  rex_version
  printf 'On your Mac, run rex hosts add <alias> ssh://%s@<host>\n' "$current_user_name"
fi
