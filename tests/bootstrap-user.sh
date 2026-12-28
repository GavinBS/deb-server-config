#!/bin/bash
source "$(dirname -- "$0")/assertions.sh"
export LINUX_CONFIG_EUID_OVERRIDE=0
export accounts="$sandbox/account homes"
mkdir -p "$accounts/root/.ssh" "$accounts/cloud/.ssh" "$accounts/old"
export passwd_db="$sandbox/passwd"
printf '%s\n' root cloud old >"$passwd_db"
stub getent <<'STUB'
#!/bin/bash
case $1:$2 in
  group:sudo) printf 'sudo:x:27:'; if [[ -f $accounts/groups ]]; then cat "$accounts/groups"; fi ;;
  passwd:*)
    grep -Fxq -- "$2" "$passwd_db" || exit 2
    case $2 in root) uid=0 ;; cloud) uid=1000 ;; *) uid=1100 ;; esac
    echo "$2:x:$uid:100::$accounts/$2:/bin/bash" ;;
  *) exit 2 ;;
esac
STUB
stub useradd <<'STUB'
#!/bin/bash
set -eu
if [[ $1 == -D ]]; then
  printf 'GROUP=100\nHOME=%s\nSHELL=/bin/bash\n' "$accounts"
  exit 0
fi
echo "useradd $*" >>"$log"
dest="$accounts/${!#}"
[[ $2 == -d && $3 == "$dest" ]] || exit 93
echo "${!#}" >>"$passwd_db"
mkdir -p "$dest"
echo "${!#}" >"$accounts/groups"
case ${OBSTACLE:-} in
  file) mkdir "$dest/.ssh"; echo keep >"$dest/.ssh/authorized_keys" ;;
  link) mkdir "$dest/.ssh"; ln -s missing "$dest/.ssh/authorized_keys" ;;
  parent) ln -s "$accounts/root/.ssh" "$dest/.ssh" ;;
esac
STUB
stub runuser <<'STUB'
#!/bin/bash
[[ $1 == -u && $3 == -- && $4 == /bin/sh ]] || exit 91
echo "runuser $1 $2" >>"$log"
shift 3
exec "$@"
STUB
stub sudo <<'STUB'
#!/bin/bash
[[ $1 == -l && $2 == -U ]] || exit 92
echo "sudo $*" >>"$log"
echo "    (ALL : ALL) ${POLICY:-ALL}"
STUB
# Emulate GNU hard-link creation without overwrites on BSD.
if [[ $(uname) == Darwin ]]; then
  stub stat <<'STUB'
#!/bin/bash
if [[ $1 == -c && $2 == %u ]]; then exec /usr/bin/stat -f %u "$3"; fi
exec /usr/bin/stat "$@"
STUB
  stub ln <<'STUB'
#!/bin/bash
if [[ $1 == -T ]]; then
  shift 2
  [[ ! -e $2 && ! -L $2 ]] || exit 1
fi
exec /bin/ln "$@"
STUB
fi
cp "$repo/scripts/bootstrap-user.sh" standalone
script=$sandbox/standalone
for user in root rex kiri linuxbrew admin ubuntu debian daemon nobody www-data systemd-test sshd bad.name Foo 5a -bad aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; do
  reject "$script" "$user"
done
reject "$script" old
contains "$out" 'User already exists'
reject "$script" good --unknown
reject "$script" good --authorized-keys a --authorized-keys b
reject env LINUX_CONFIG_EUID_OVERRIDE=99 "$script" good
reject env SUDO_USER=root SUDO_UID=0 "$script" good
reject env SUDO_USER=cloud SUDO_UID=998 "$script" good
reject "$script" good
# Exercise real ssh-keygen with a test key independent of the login user.
key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
if ! command -v ssh-keygen >/dev/null; then
  stub ssh-keygen <<'STUB'
#!/bin/bash
if [[ $2 == - ]]; then read -r line; else line=$(cat "$2"); fi
[[ $line == 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' ]] || exit 1
echo '256 SHA256:test'
STUB
  printf 'ssh-keygen is missing. Using the format validation stub.\n'
fi
for option in 'command="echo test"' restrict from=host no-port-forwarding no-pty cert-authority no-agent-forwarding environment=A=B; do
  printf '%s\n%s %s\n' "$key" "$option" "$key" > keys
  reject "$script" good --authorized-keys keys
  contains "$out" --authorized-keys
done
for invalid in '' '# Empty' 'ssh-ed25519 invalid' 'ssh-rsa bad'; do
  printf '%s\n' "$invalid" > keys
  reject "$script" good --authorized-keys keys
done
printf '%s\n%s\n' "$key" "$key" > keys
reject "$script" good --authorized-keys keys
contains "$out" 'Multiple public keys require terminal confirmation'
printf '# Example\n\n%s test' "$key" >keys
ln -s keys symlink
ln -s "$sandbox" parent
reject "$script" good --authorized-keys symlink
reject "$script" good --authorized-keys parent/keys
[[ ! -s $log ]] || fail 'Account created despite validation failure'
# Stub the account database separately from the filesystem so a stale home can exist without an account.
mkdir -p "$accounts/stale/.ssh"
echo previous >"$accounts/stale/.ssh/authorized_keys"
ln -s missing "$accounts/dangling"
for user in stale dangling; do
  reject "$script" "$user" --authorized-keys keys
  contains "$out" 'Planned home already exists'
  absent "$passwd_db" "$user"
  absent "$log" 'useradd '
done
contains "$accounts/stale/.ssh/authorized_keys" previous
[[ -L $accounts/dangling ]] || fail 'Stale symlink was modified'
reject env POLICY="NOPASSWD: ALL" "$script" badpolicy --authorized-keys keys
contains "$out" sudoers
for type in file link parent; do
  reject env OBSTACLE="$type" "$script" "test$type" --authorized-keys keys
  contains "$out" 'The user was created. Inspect the account and directories manually.'
done
contains "$accounts/testfile/.ssh/authorized_keys" keep
[[ -L $accounts/testlink/.ssh/authorized_keys ]] || fail 'Dangling symlink was overwritten'
absent "$log" runuser
cp keys "$accounts/cloud/.ssh/authorized_keys"
ok env SUDO_USER=cloud SUDO_UID=1000 "$script" via_sudo
cp keys "$accounts/root/.ssh/authorized_keys"
ok "$repo/linux" bootstrap-user via_root
ok env SUDO_USER=root "$script" explicit --authorized-keys keys
for user in via_sudo via_root explicit; do
  dir="$accounts/$user/.ssh"
  contains "$log" "runuser -u $user"
  contains "$log" "-G sudo $user"
  contains "$log" "sudo -l -U $user"
  [[ $(mode "$dir") == 700 && $(mode "$dir/authorized_keys") == 600 ]] || fail 'Incorrect SSH permissions'
  [[ $(cat "$dir/authorized_keys") == "$key" ]] || fail 'Incorrect public key contents'
done
contains "$out" 'sudo -k -v'
contains "$out" 'PasswordAuthentication yes'
contains "$out" 'passwd explicit'
printf 'Passed standalone bootstrap, key source, and unprivileged key publication tests\n'
