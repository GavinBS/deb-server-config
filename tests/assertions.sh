#!/bin/bash
# Confine writes to a private temporary directory. Copy only project files, leaving repository metadata behind.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
sandbox=$(mktemp -d /tmp/linux-config.XXXXXXXX)
sandbox=$(cd -- "$sandbox" && pwd -P)
trap 'rm -rf -- "$sandbox"' EXIT
export HOME="$sandbox/test home" TMPDIR="$sandbox/tmp" USER=tester
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export XDG_RUNTIME_DIR="$TMPDIR" XDG_STATE_HOME="$HOME/.local/state"
export repo="$sandbox/test repo" bin="$sandbox/bin" log="$sandbox/calls"
export LINUX_CONFIG_OS_OVERRIDE=Linux LINUX_CONFIG_ARCH_OVERRIDE=x86_64
export LINUX_CONFIG_USER_OVERRIDE=tester LINUX_CONFIG_EUID_OVERRIDE=1001
export LINUX_CONFIG_OS_RELEASE_FILE="$sandbox/os-release" LINUX_CONFIG_APT_ROOT="$sandbox/system"
export LINUX_CONFIG_REX_BIN="$bin/rex" LINUX_CONFIG_BREW_BIN="$bin/brew"
unset SUDO_USER SUDO_UID LINUX_CONFIG_LOCK_HELD CDPATH BASH_ENV
mkdir -p "$HOME" "$TMPDIR" "$repo" "$bin" "$LINUX_CONFIG_APT_ROOT"
cp -R "$root/linux" "$root/aptfile" "$root/brewfile" "$root/scripts" "$root/dotfiles" "$repo/"
printf 'ID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=noble\n' > "$sandbox/release"
ln -s release "$LINUX_CONFIG_OS_RELEASE_FILE"
export PATH="$bin:/usr/bin:/bin:$PATH"
cd -- "$sandbox"
out="$sandbox/result"
: >"$log"

fail() { printf 'Test failure: %s\n' "$*" >&2; if [[ -f $out ]]; then cat "$out" >&2; fi; exit 1; }
ok() { "$@" </dev/null >"$out" 2>&1 || fail "Unexpected failure: $*"; }
reject() { if "$@" </dev/null >"$out" 2>&1; then fail "Unexpected success: $*"; fi; }
contains() { grep -Fq -- "$2" "$1" || fail "Expected to find $2"; }
absent() { if grep -Fq -- "$2" "$1"; then fail "Unexpectedly found $2"; fi; }
stub() { cat >"$bin/$1"; chmod +x "$bin/$1"; }
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

# Block real system changes even when a test omits a stub.
for tool in sudo apt-get apt-config apt-cache dpkg dpkg-query useradd usermod passwd runuser getent \
    curl git brew gpg rex systemctl ya chsh; do
  stub "$tool" <<'BLOCK'
#!/bin/bash
printf 'Blocked command: %s %s\n' "$0" "$*" >&2
exit 98
BLOCK
done
stub flock <<'LOCK'
#!/bin/bash
echo "flock $*" >>"$log"
[[ -z ${BUSY:-} ]]
LOCK
