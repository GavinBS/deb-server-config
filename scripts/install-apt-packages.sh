#!/bin/bash
# Manage sources, refresh indexes, and install missing packages. Never remove system packages automatically.
set -euo pipefail
[[ $# == 0 || ( $# == 1 && $1 == --install-only ) ]] || { printf 'Usage: install-apt-packages.sh [--install-only]\n' >&2; exit 2; }
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$repo_dir/scripts/lib/platform.sh"
source "$repo_dir/scripts/lib/output.sh"
source "$repo_dir/scripts/setup-rex-server.sh"
require_linux_host
load_debian_ubuntu_release
require_non_root_user
read_aptfile "$repo_dir/aptfile"
deb_arch=$(detect_deb_arch)
apt_root=${LINUX_CONFIG_APT_ROOT:-}
fail() { linux_message error '%s' "$*" >&2; exit 1; }

installed() {
  local status
  status=$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null) || {
    [[ $? == 1 ]] || fail "Could not query dpkg for $1"
    return 1
  }
  [[ $status == *' ok installed' ]]
}
audit=$(dpkg --audit)
[[ -z $audit ]] || fail "Repair the dpkg issues before continuing: $audit"
for pkg in docker-ce docker.io podman-docker; do
  if installed "$pkg"; then fail "Kiri may conflict with installed package $pkg. Resolve the conflict manually."; fi
done
if installed rex; then
  verify_rex || fail 'The installed rex conflicts with Superlogical Rex. Check whether it is the distribution Perl rex.'
fi
if [[ $distro_id == ubuntu ]]; then
  linux_message warning 'Enable universe in the official Ubuntu sources to make stow available.'
fi

apt_get() { sudo apt-get -o DPkg::Lock::Timeout=60 "$@"; }
update_indexes() { apt_get -o APT::Update::Error-Mode=any update; }
for pkg in ca-certificates curl gnupg; do
  if ! installed "$pkg"; then
    update_indexes
    if [[ $# == 0 ]]; then
      apt_get install -y --no-remove ca-certificates curl gnupg
    else
      apt_get install -y --no-remove --no-upgrade ca-certificates curl gnupg
    fi
    break
  fi
done

# Download and verify both keys in a private directory, then stage and replace each file as root in its destination directory.
work=$(mktemp -d "${TMPDIR:-/tmp}/linux-apt.XXXXXXXX")
pending=''
cleanup() {
  if [[ -n $pending ]]; then sudo rm -f -- "$pending" || true; fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
publish() {
  local input=$1 dest="$apt_root$2"
  [[ ! -L $dest && ( ! -e $dest || -f $dest ) ]] || fail "APT target must be a regular file: $dest"
  if [[ ! -d ${dest%/*} ]]; then sudo install -d -m 0755 "${dest%/*}"; fi
  pending=$(sudo mktemp "$dest.tmp.XXXXXXXX")
  sudo install -m 0644 "$input" "$pending"
  sudo mv -fT -- "$pending" "$dest"
  pending=''
}
rex_uri=https://pkgs.superlogical.com/rex/apt
kiri_uri=https://download.runkiri.com
rex_key=/usr/share/keyrings/rex-archive-keyring.gpg
kiri_key=/etc/apt/keyrings/kiri-archive-key.asc
curl -fsSL --proto '=https' https://pkgs.superlogical.com/rex/keys/rex-archive-keyring.gpg -o "$work/rex.gpg"
curl -fsSL --proto '=https' "$kiri_uri/kiri-archive-key.asc" -o "$work/kiri.asc"
for key in rex.gpg kiri.asc; do
  gpg --homedir "$work" --batch --show-keys "$work/$key"
done
write_source() {
  printf 'Types: deb\nURIs: %s\nSuites: stable\nComponents: main\nArchitectures: %s\nSigned-By: %s\n' \
    "$2" "$deb_arch" "$3" >"$work/$1.sources"
  publish "$work/$1.sources" "/etc/apt/sources.list.d/$1.sources"
}
cat >"$work/rex.pref" <<'PIN'
Package: rex
Pin: origin "pkgs.superlogical.com"
Pin-Priority: 991

Package: rex
Pin: release *
Pin-Priority: -1
PIN
publish "$work/rex.pref" /etc/apt/preferences.d/rex.pref
publish "$work/rex.gpg" "$rex_key"
publish "$work/kiri.asc" "$kiri_key"
write_source rex "$rex_uri" "$rex_key"
write_source kiri "$kiri_uri" "$kiri_key"
update_indexes

# Verify the candidate itself. Reject it if the same version also appears in an unknown source.
verify_candidate() {
  local candidate
  candidate=$(LC_ALL=C apt-cache policy "$1" | awk '$1=="Candidate:" {print $2}')
  [[ -n $candidate && $candidate != '(none)' ]] || fail "No candidate version for $1."
  LC_ALL=C apt-cache madison "$1" | awk -F '|' -v uri="$2" -v version="$candidate" '
    {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2)
      if ("v" $2 != "v" version) next
      sub(/^[[:space:]]+/, "", $3)
      split($3, fields, /[[:space:]]+/)
      sub(/\/$/, "", fields[1])
      if (fields[1] == uri) good=1
      else bad=1
    }
    END {exit (!good || bad)}
  ' || fail "Rejecting $1 candidate ${candidate}. Could not verify $2 as its sole official source."
}
verify_candidate rex "$rex_uri"
verify_candidate kiri "$kiri_uri"
if [[ $# == 0 ]]; then apt_get upgrade --no-remove; fi
missing=()
for pkg in "${apt_packages[@]}"; do
  if ! installed "$pkg"; then missing+=("$pkg"); fi
done
if [[ ${#missing[@]} -gt 0 ]]; then apt_get install --no-remove "${missing[@]}"; fi
verify_rex || fail 'Could not verify the package ownership, executable status, or version of /usr/bin/rex after installation.'
installed kiri || fail 'Could not verify that kiri is installed.'
if [[ -e $apt_root/var/run/reboot-required ]]; then linux_message warning 'The system requires a reboot. Reboot manually when convenient.'; fi
