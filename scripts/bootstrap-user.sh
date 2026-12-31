#!/bin/bash
# Run standalone or via deb bootstrap-user.
# Verify public keys before creating the account, then publish as the new user.
set -euo pipefail
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
usage() {
  printf '%s\n' 'Usage: deb bootstrap-user <user> [--authorized-keys <file>]' \
    '       bootstrap-user.sh <user> [--authorized-keys <file>]' >&2
  exit 2
}
[[ ${DEB_CONFIG_EUID_OVERRIDE:-$EUID} == 0 ]] || die 'Run as root or with sudo.'
[[ $# == 1 || ( $# == 3 && $2 == --authorized-keys && -n $3 ) ]] || usage
target_user=$1
[[ $target_user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die 'Invalid username.'
case $target_user in
  root|rex|linuxbrew|kiri|ubuntu|debian|admin|daemon|nobody|www-data|sshd|systemd-*|\
  bin|sys|sync|games|man|lp|mail|news|uucp|proxy|backup|list|irc|_apt|systemd|sudo|\
  messagebus|polkitd|redis|postgres|mysql|docker|ec2-user|azureuser|opc|centos|rocky|almalinux)
    die "System or reserved username: $target_user" ;;
esac
for tool in getent useradd usermod passwd ssh-keygen sudo runuser mktemp ln chmod rm cat mkdir grep stat id; do
  command -v "$tool" >/dev/null || die "Missing ${tool}. Check the base system and run apt-get install -y sudo openssh-client git ca-certificates first."
done
getent group sudo >/dev/null || die 'Missing sudo group. Check the sudo package and system groups.'
if getent passwd "$target_user" >/dev/null; then
  die 'User already exists. Choose a new username.'
else
  [[ $? == 2 ]] || die 'Could not reliably query the account database.'
fi

# Read home directories from the account database. Reject symlinks in the key source path.
check_path() {
  local path=$1
  [[ $path == /* && $path != / && $path != *$'\n'* ]] || die "Unsafe path: $path"
  while [[ -n $path ]]; do
    [[ ! -L $path ]] || die "Refusing symlink: $path"
    path=${path%/*}
  done
}
account() {
  local row name
  row=$(getent passwd "$1") || die "Could not read account: $1"
  IFS=: read -r name _ uid _ _ home _ <<<"$row"
  [[ $name == "$1" && $uid =~ ^[0-9]+$ && $home == /* && $home != / ]] || die 'Invalid account record.'
}
if [[ $# == 3 ]]; then
  source_path=$3
  [[ $source_path == /* ]] || source_path="$(pwd -P)/$source_path"
else
  if [[ -n ${SUDO_USER:-} ]]; then
    [[ $SUDO_USER != root && $SUDO_USER != -* ]] || die 'Could not verify the sudo caller. Specify --authorized-keys explicitly.'
    account "$SUDO_USER"
    [[ $uid != 0 && $uid == "${SUDO_UID:-}" ]] || die 'SUDO_UID does not match the source account.'
  else
    account root
    [[ $uid == 0 ]] || die 'Unexpected root account record.'
  fi
  source_path="$home/.ssh/authorized_keys"
fi
check_path "$source_path"
[[ -f $source_path && -r $source_path ]] || die "Expected a readable regular public key file: $source_path"
keys=()
while IFS= read -r line || [[ -n $line ]]; do
  read -r kind blob _ <<<"$line"
  case $kind in
    ''|'#'*) continue ;;
    ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|\
    sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
    *) die 'Restricted key options or unknown public key type. Use --authorized-keys with a file containing an unrestricted public key.' ;;
  esac
  # Copy only the algorithm and key data so comments and other fields cannot become options.
  key="$kind $blob"
  fp=$(printf '%s\n' "$key" | ssh-keygen -lf -) || die 'Invalid SSH public key.'
  [[ -n $fp ]] || die 'Could not read the public key fingerprint.'
  printf 'Public key fingerprint %s\n' "$fp"
  keys+=("$key")
done < "$source_path"
[[ ${#keys[@]} -gt 0 ]] || die 'The source contains no valid public keys.'
if [[ ${#keys[@]} -gt 1 ]]; then
  [[ -t 0 && -t 1 ]] || die 'Multiple public keys require terminal confirmation. Use --authorized-keys with a single-key file.'
  read -r -p 'Allow all listed keys to log in as the new sudo user? Type yes to confirm: ' answer
  [[ $answer == yes ]] || die 'Cancelled.'
fi

# Check for a stale home and keys even when the account is absent from the database.
defaults=$(useradd -D) || die 'Could not read useradd defaults. Account creation stopped.'
base_home=/home
while IFS= read -r setting; do
  case $setting in HOME=?*) base_home=${setting#HOME=} ;; esac
done <<<"$defaults"
planned_home="${base_home%/}/$target_user"
[[ ! -e $planned_home && ! -L $planned_home ]] || die "Planned home already exists. Account creation stopped: $planned_home"
check_path "$planned_home"
useradd -m -d "$planned_home" -s /bin/bash -p '!' -G sudo "$target_user"
account "$target_user"
check_path "$home"
[[ $uid != 0 && -d $home ]] || die 'Unexpected home directory for the new user. Inspect the newly created account.'
# Verify group membership and effective sudo access. Reject unexpected passwordless policies.
group=$(getent group sudo)
[[ ,${group##*:}, == *",$target_user,"* ]] || die 'The new user is missing from the sudo group. Inspect the newly created account.'
policy=$(sudo -l -U "$target_user") || die 'Check the %sudo group policy in /etc/sudoers.'
if [[ $policy == *NOPASSWD:* ]] ||
   ! grep -Eq '^[[:space:]]*\(ALL([[:space:]]*:[[:space:]]*ALL)?\)[[:space:]]+(PASSWD:[[:space:]]*)?ALL[[:space:]]*$' <<<"$policy"; then
  die 'Could not verify that sudo requires a password. Check /etc/sudoers and the newly created account.'
fi
dest="$home/.ssh/authorized_keys"
[[ ! -L $home/.ssh && ! -e $dest && ! -L $dest ]] || die 'Refusing an existing authorized_keys or a symlinked .ssh directory. The user was created. Inspect the account and directories manually.'
# Pass keys on stdin and paths as separate arguments. Publish with a hard link to prevent overwrites.
printf '%s\n' "${keys[@]}" | runuser -u "$target_user" -- /bin/sh -ec '
  umask 077
  cd "$1"
  test "$(stat -c %u .)" = "$(id -u)" || { echo "HOME is not owned by the new user." >&2; exit 1; }
  test ! -L .ssh
  if ! test -d .ssh; then mkdir .ssh; fi
  chmod 700 .ssh
  cd .ssh
  tmp=$(mktemp ./keys.XXXXXXXX)
  trap "rm -f -- \"$tmp\"" EXIT
  cat > "$tmp"
  chmod 600 "$tmp"
  ln -T -- "$tmp" authorized_keys
  ssh-keygen -lf authorized_keys
' sh "$home"

printf 'Keep this SSH session open. In a second terminal, verify public-key login as %s and run sudo -k -v before closing this session.\n' "$target_user"
printf 'If sshd uses PasswordAuthentication yes, setting a password may allow SSH password login. Check the SSH policy first.\n'
if [[ -t 0 && -t 1 && -z ${DEB_CONFIG_EUID_OVERRIDE:-} ]]; then
  passwd "$target_user"
else
  printf 'The password is still locked. As root, run passwd %s in a terminal.\n' "$target_user"
fi
printf 'After verification, clone the repository as the new user, enter it, and run ./deb switch.\n'
