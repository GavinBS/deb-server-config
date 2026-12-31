#!/bin/bash
source "$(dirname -- "$0")/assertions.sh"
linux=$repo/linux
ok "$linux" help
ok env LINUX_CONFIG_OS_OVERRIDE=Darwin "$linux" help
contains "$out" 'New host setup (Debian, amd64 or arm64)'
absent "$out" Ubuntu
contains "$out" rex-install
contains "$out" 'linux apt [--install-only]'
contains "$out" 'linux brew list|update|upgrade|install'
contains "$out" 'scripts/bootstrap-user.sh <user>'
contains "$out" 'In a second terminal'
contains "$out" 'ssh -o PreferredAuthentications=publickey <user>@<host>'
contains "$out" 'Run sudo -k -v as the new user'
contains "$out" 'As the new user, clone this repository, enter it, and run ./linux switch.'
contains "$out" './linux stow [--simulate]'
contains "$out" 'sudo kiri host-access "$USER"'
contains "$out" '~/.config/git/config'
reject "$linux" invalid
reject env LINUX_CONFIG_OS_OVERRIDE=Darwin "$linux" switch
contains "$out" 'Debian Linux is required.'
reject env LINUX_CONFIG_OS_OVERRIDE=Darwin "$repo/scripts/sync-yazi-plugins.sh"
contains "$out" 'Debian Linux is required.'
printf 'ID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=noble\n' >ubuntu
printf 'ID=centos\nVERSION_CODENAME=x\n' >centos
for distro in ubuntu centos; do
  for sub in switch apt brew install stow rex-install; do
    reject env LINUX_CONFIG_OS_RELEASE_FILE="$sandbox/$distro" "$linux" "$sub"
    contains "$out" "Debian is required. Detected: $distro"
  done
  reject env LINUX_CONFIG_OS_RELEASE_FILE="$sandbox/$distro" "$repo/scripts/sync-yazi-plugins.sh"
  contains "$out" "Debian is required. Detected: $distro"
done
[[ ! -s $log ]] || fail 'Unsupported hosts reached deployment'
for sub in switch apt brew install stow rex-install; do
  reject env LINUX_CONFIG_EUID_OVERRIDE=0 "$linux" "$sub"
  contains "$out" 'Run as a regular user'
  reject "$linux" "$sub" --oops
done
reject env BUSY=1 "$linux" switch
contains "$out" 'Could not acquire the user lock'
printf 'ID=debian\nVERSION_ID="12"\nVERSION_CODENAME=bookworm\n' >bookworm

# Confine system writes to the test APT root and never invoke real sudo.
stub sudo <<'STUB'
#!/bin/bash
set -eu
echo "sudo $*" >>"$log"
case $1 in
  apt-get) [[ $2 == -o && $3 == DPkg::Lock::Timeout=60 ]] || exit 88
    if [[ $4 == install ]]; then
      if [[ $* == *"ca-certificates curl gnupg"* ]]; then touch "$TMPDIR/base"; fi
      [[ $* == *--no-remove* ]] || exit 87
      if [[ $* == *" rex"* ]]; then touch "$TMPDIR/installed"; fi
    fi ;;
  install|mktemp|mv|rm)
    [[ ${!#} == "$LINUX_CONFIG_APT_ROOT/"* ]] || exit 89
    if [[ -n ${FAIL_PUBLISH:-} && ( $1 == mv || $1 == rm ) ]]; then exit 91; fi
    if [[ $1 == mv ]]; then
      [[ $4 == "$LINUX_CONFIG_APT_ROOT/"* ]] || exit 89
      exec /bin/mv -f "$4" "$5"
    fi
    exec "$@" ;;
  *) exit 90 ;;
esac
STUB
stub dpkg <<'STUB'
#!/bin/bash
case $1 in
  --print-architecture) echo "${DEB_ARCH:-amd64}" ;;
  --audit) printf '%s' "${AUDIT:-}" ;;
  -S) [[ $2 == /usr/bin/rex ]] || exit 1; echo "${OWNER:-rex}: /usr/bin/rex" ;;
  *) exit 1 ;;
esac
STUB
stub dpkg-query <<'STUB'
#!/bin/bash
pkg=${!#}
case $pkg in
  docker*|podman-docker) [[ $pkg == "${CONFLICT:-}" ]] || exit 1 ;;
  ca-certificates|curl|gnupg) [[ -z ${BARE:-} || -e $TMPDIR/base ]] || exit 1 ;;
  rex|kiri) [[ -e $TMPDIR/installed || ${CONFLICT:-} == rex ]] || exit 1 ;;
  stow) exit 1 ;;
esac
if [[ $2 == *Maintainer* ]]; then
  [[ $2 == '-f=${Status}\t${Section}\t${Maintainer}\t${Original-Maintainer}\t${Version}\n' ]] || exit 92
  printf 'install ok installed\t%s\t%s\t%s\t1.2.0\n' \
    "${SECTION:-utils}" "${MAINTAINER:-Superlogical}" "${ORIGINAL_MAINTAINER:-}"
else
  echo 'install ok installed'
fi
STUB
stub curl <<'STUB'
#!/bin/bash
echo "curl $*" >>"$log"
if [[ $* == *raw.githubusercontent.com/Homebrew/install/HEAD/install.sh* ]]; then
  echo 'cp "$bin/installer" "$LINUX_CONFIG_BREW_BIN"'
else
  [[ ${!#} == "$TMPDIR/"* ]] || exit 1
  echo 'key' >"${!#}"
fi
STUB
stub gpg <<'STUB'
#!/bin/bash
[[ -s ${!#} && $* == *--show-keys* ]]
STUB
stub apt-cache <<'STUB'
#!/bin/bash
echo "cache $*" >>"$log"
[[ $LC_ALL == C ]] || exit 99
case $2 in
  rex) url=https://pkgs.superlogical.com/rex/apt ;;
  kiri) url=https://download.runkiri.com ;;
esac
if [[ $1 == policy ]]; then
  echo "  Candidate: ${CANDIDATE:-1.2.0}"
else
  echo "  $2 | 1.1.0 | $url stable/main amd64 Packages"
  if [[ ${BAD:-} == "$2" ]]; then url=$url.fake; fi
  echo "  $2 | 1.2.0 | $url stable/main amd64 Packages"
  if [[ ${AMBIGUOUS:-} == "$2" ]]; then echo "  $2 | 1.2.0 | https://other.test x"; fi
fi
STUB
stub rex <<'STUB'
#!/bin/bash
echo "rex $*" >>"$log"
if [[ $1 == version ]]; then
  if [[ $PWD != / ]]; then echo "Unsafe working directory for version check: $PWD" >&2; exit 93; fi
  echo "${VERSION_TEXT:-rex 1.2.0}"
fi
STUB
stub systemctl <<'STUB'
#!/bin/bash
echo "systemctl $*" >>"$log"
if [[ -n ${NOISY_SYSTEMCTL:-} ]]; then
  echo "systemctl-stdout-$2"
  echo "systemctl-stderr-$2" >&2
fi
[[ $1 == --user && $2 != "${INACTIVE:-}" ]] || exit 1
case $2 in is-enabled) echo enabled ;; is-active) echo active ;; esac
STUB
stub brew <<'STUB'
#!/bin/bash
set -eu
echo "brew $*" >>"$log"
# Give the full switch run a distinct input file. Only the read-only check should receive /dev/null.
if [[ -n ${CHECK_STDIN:-} && ! ( $1 == bundle && ${2:-} == cleanup && $* != *--force* ) ]]; then
  [[ ! /dev/stdin -ef /dev/null ]] || { echo "Unexpected stdin during regular Brew operation: $*" >&2; exit 52; }
fi
case $1 in
  shellenv) echo 'export BREW_READY=1' ;;
  update|upgrade|list) ;;
  bundle)
    manifest=${3#--file=}
    [[ -f $manifest ]] || exit 53
    if [[ $manifest == "$repo/brewfile" ]]; then
      [[ $HOMEBREW_NO_AUTO_UPDATE == 1 && $HOMEBREW_BUNDLE_NO_UPGRADE == 1 ]] || exit 54
    else
      [[ $BREW_READY == 1 ]] || exit 55
      if [[ $(uname) == Darwin ]]; then perm=$(stat -f %Lp "$manifest"); else perm=$(stat -c %a "$manifest"); fi
      [[ $perm == 400 ]] || exit 56
      if [[ $2 == install ]]; then echo "$manifest" >"$TMPDIR/manifest"; fi
      [[ $(cat "$TMPDIR/manifest") == "$manifest" ]] || exit 57
    fi
    if [[ $2 == cleanup && $* != *--force* ]]; then
      [[ $* != *--zap* && /dev/stdin -ef /dev/null ]] || { echo 'Invalid read-only cleanup check arguments or stdin' >&2; exit 58; }
      if [[ -n ${FAIL_CHECK:-} ]]; then exit 59; fi
      if [[ ${CHANGE:-} == after ]]; then echo '# after' >>"$repo/brewfile"; fi
    fi ;;
  *) exit 60 ;;
esac
STUB
# Simulate every declared link here. The Stow suite covers a full live deployment in isolation.
stub stow <<'STUB'
#!/bin/bash
echo "stow ${!#}" >>"$log"
if [[ $* != *--simulate* ]]; then
  source "$repo/scripts/lib/stow-packages.sh"
  package=${!#}
  select_stow_package "$package"
  for f in "${required_configs[@]}"; do
    if [[ ! -L $HOME/$f ]]; then
      [[ $f != */* ]] || mkdir -p "$HOME/${f%/*}"
      ln -s "$repo/dotfiles/$package/$f" "$HOME/$f"
    fi
  done
fi
STUB
stub ya <<'STUB'
#!/bin/bash
echo "ya $*" >>"$log"
if [[ $2 == list ]]; then echo "${PLUGINS:-plugin (=abcdef)}"; exit 0; fi
if [[ -n ${FAIL_YA:-} ]]; then echo 'Original plugin error' >&2; exit 29; fi
printf 'Fetching package `plugin`\nHEAD is now at abc123 done\nDone!\n'
if [[ ${CHANGE:-} == before ]]; then echo '# before' >>"$repo/brewfile"; fi
STUB

: >"$log"
reject env DEB_ARCH=i386 "$linux" apt
contains "$out" 'Unsupported Debian architecture i386. Use amd64 or arm64.'
for pkg in docker-ce docker.io podman-docker; do
  reject env CONFLICT=$pkg "$linux" apt
  contains "$out" "$pkg"
done
touch Rexfile
for sub in apt rex-install; do
  for field in 'MAINTAINER=Debian Perl Group' 'MAINTAINER=Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>' \
               'SECTION=perl' 'SECTION=universe/perl' 'ORIGINAL_MAINTAINER=Debian Tools' 'MAINTAINER=LibPerl'; do
    reject env CONFLICT=rex "$field" "$linux" "$sub"
    contains "$out" 'Perl rex'
  done
  reject env CONFLICT=rex SECTION=perl MAINTAINER='Ubuntu Developers' "$linux" "$sub"
  contains "$out" 'Perl rex'
done
absent "$log" 'rex version'
absent "$log" 'rex server'
reject env AUDIT=broken "$linux" apt
contains "$out" broken
absent "$log" sudo
reject env FAIL_PUBLISH=1 "$linux" apt
contains "$log" 'sudo rm -f --'
if compgen -G "$TMPDIR/linux-apt.*" >/dev/null; then fail 'Private APT directory was left behind'; fi
for bad in BAD=rex BAD=kiri AMBIGUOUS=rex CANDIDATE=1.0 'CANDIDATE=(none)'; do
  reject env "$bad" "$linux" apt
  contains "$out" 'candidate'
done
absent "$log" 'upgrade'
absent "$log" 'install --no-remove'
: >"$log"
mkdir -p "$LINUX_CONFIG_APT_ROOT/var/run"
touch "$LINUX_CONFIG_APT_ROOT/var/run/reboot-required"
printf 'Test input\n' >"$TMPDIR/non-null-stdin"
env CHECK_STDIN=1 LINUX_CONFIG_USER_OVERRIDE=debian BARE=1 NOISY_SYSTEMCTL=1 INACTIVE=is-active \
  "$linux" switch <"$TMPDIR/non-null-stdin" >"$out" 2>&1 || fail 'Full switch run failed'
contains "$log" 'systemctl --user is-enabled rex.socket'
contains "$log" 'systemctl --user is-active rex.socket'
absent "$out" 'systemctl-stdout-'
absent "$out" 'systemctl-stderr-'
contains "$out" 'first deployment for cloud default account "debian"'
contains "$out" 'plugin  abc123'
contains "$out" './linux rex-install'
contains "$out" 'Reboot manually'
absent "$log" 'rex server'
absent "$log" 'systemctl --user start'
contains "$log" 'install -y --no-remove ca-certificates curl gnupg'
contains "$log" 'APT::Update::Error-Mode=any update'
contains "$log" 'install --no-remove stow rex kiri'
contains "$log" '--no-upgrade --verbose'
contains "$log" '--force --formula --cask --zap'
[[ $(grep -c 'brew bundle cleanup' "$log") == 2 && $(grep -c '^flock' "$log") == 1 ]] || fail 'Incorrect lock or cleanup count'
[[ ! -e $(cat "$TMPDIR/manifest") ]] || fail 'Manifest snapshot was left behind'
last=0
for stage in 'cache madison kiri' 'upgrade --no-remove' 'brew update --verbose' 'brew upgrade' 'brew bundle install' 'stow fish' 'ya pkg install' 'ya pkg upgrade' 'brew bundle cleanup'; do
  first=$(grep -nF "$stage" "$log" | sed -n '1s/:.*//p')
  [[ $first -gt $last ]] || fail "Stage out of order: $stage"
  last=$first
done
apt=$LINUX_CONFIG_APT_ROOT/etc/apt
pin=$apt/preferences.d/rex.pref
contains "$pin" 'Pin: origin "pkgs.superlogical.com"'
contains "$pin" 'Pin-Priority: 991'
contains "$pin" 'Pin: release *'
contains "$pin" 'Pin-Priority: -1'
[[ $(grep -c '^Package: rex$' "$pin") == 2 ]] || fail 'Expected two Rex pin records'
for pkg in rex kiri; do
  src="$apt/sources.list.d/$pkg.sources"
  contains "$src" 'Architectures: amd64'
  key=$(sed -n 's/^Signed-By: //p' "$src")
  [[ $(mode "$LINUX_CONFIG_APT_ROOT$key") == 644 ]] || fail 'Incorrect keyring permissions'
done
contains "$apt/sources.list.d/rex.sources" 'URIs: https://pkgs.superlogical.com/rex/apt'
contains "$apt/sources.list.d/kiri.sources" 'URIs: https://download.runkiri.com'
contains "$log" 'curl -fsSL --proto =https https://pkgs.superlogical.com/rex/keys/rex-archive-keyring.gpg -o'
contains "$log" 'curl -fsSL --proto =https https://download.runkiri.com/kiri-archive-key.asc -o'

: >"$log"
mv "$bin/brew" "$bin/installer"
rm "$TMPDIR/base"
ok env BARE=1 LINUX_CONFIG_OS_RELEASE_FILE="$sandbox/bookworm" "$linux" install
contains "$log" '--no-upgrade ca-certificates curl gnupg'
contains "$log" 'curl -fsSL --proto =https https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh'
contains "$log" 'brew bundle install'
absent "$log" ' upgrade'
absent "$log" 'brew update'
absent "$log" 'cleanup'
absent "$log" 'stow fish'
for cmd in list update upgrade install; do ok "$linux" brew "$cmd"; done
for fault in CHANGE=before FAIL_YA=1 CHANGE=after FAIL_CHECK=1; do
  : >"$log"
  reject env "$fault" "$linux" switch
  case $fault in
    CHANGE=*) contains "$out" 'The brewfile changed' ;;
    FAIL_YA=*) contains "$out" 'Original plugin error' ;;
    FAIL_CHECK=*) contains "$out" 'verifying Linuxbrew cleanup in read-only mode' ;;
  esac
  case $fault in
    CHANGE=before|FAIL_YA=1) absent "$log" cleanup ;;
    *) [[ $(grep -c 'brew bundle cleanup' "$log") == 2 ]] || fail 'Expected cleanup and its read-only verification' ;;
  esac
  [[ ! -e $(cat "$TMPDIR/manifest") ]] || fail 'Manifest snapshot was left behind after failure'
done
: >"$log"
ok env PLUGINS=unlocked "$repo/scripts/sync-yazi-plugins.sh"
contains "$log" 'ya pkg upgrade'
absent "$log" 'ya pkg install'
rm "$HOME/.config/yazi/package.toml"
ln -s "$repo/brewfile" "$HOME/.config/yazi/package.toml"
reject "$repo/scripts/sync-yazi-plugins.sh"
contains "$out" 'managed Yazi'
: >"$log"
reject env OWNER=foo "$linux" rex-install
reject env VERSION_TEXT='(R)?ex Perl' "$linux" rex-install
reject env INACTIVE=show-environment "$linux" rex-install
contains "$out" 'rex server start'
absent "$log" 'rex server install'
ok "$linux" rex-install --user
contains "$log" 'rex server install --user'
contains "$out" 'enabled'
contains "$out" 'active'
contains "$out" 'rex hosts add'
ok "$linux" rex-install
contains "$out" linger
reject env INACTIVE=is-active "$linux" rex-install
printf 'Passed CLI, APT, Rex, install-only, and full switch tests\n'
