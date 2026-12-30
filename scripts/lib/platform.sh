#!/usr/bin/env bash
# Shared helpers for host and user checks, manifest parsing, and locking.

linux_os_name() {
  printf '%s\n' "${LINUX_CONFIG_OS_OVERRIDE:-$(uname -s)}"
}

linux_arch_name() {
  printf '%s\n' "${LINUX_CONFIG_ARCH_OVERRIDE:-$(uname -m)}"
}

require_linux_host() {
  [[ $(linux_os_name) == Linux ]] || {
    printf 'Ubuntu / Debian Linux is required.\n' >&2
    return 1
  }
  case "$(linux_arch_name)" in
    x86_64|aarch64|arm64) ;;
    *)
      printf 'Unsupported Linux architecture: %s (expected x86_64 or aarch64).\n' "$(linux_arch_name)" >&2
      return 1
      ;;
  esac
}

# Validate and read OS release fields. Tests can supply LINUX_CONFIG_OS_RELEASE_FILE.
load_debian_ubuntu_release() {
  local os_release=${LINUX_CONFIG_OS_RELEASE_FILE:-/etc/os-release}
  local line key value
  distro_id=''
  distro_version_id=''
  distro_codename=''
  # Official images often link /etc/os-release to /usr/lib/os-release. Read fields as data.
  [[ -f $os_release && -r $os_release ]] || {
    printf 'Could not read OS release information: %s\n' "$os_release" >&2
    return 1
  }
  while IFS= read -r line || [[ -n $line ]]; do
    case "$line" in
      ''|'#'*) continue ;;
      *=*)
        key=${line%%=*}
        value=${line#*=}
        value=${value#\"}
        value=${value%\"}
        value=${value#\'}
        value=${value%\'}
        case "$key" in
          ID) distro_id=$value ;;
          VERSION_ID) distro_version_id=$value ;;
          VERSION_CODENAME) distro_codename=$value ;;
        esac
        ;;
    esac
  done < "$os_release"
  case "$distro_id" in
    ubuntu|debian) ;;
    *)
      printf 'Ubuntu or Debian LTS is required. Detected: %s\n' "${distro_id:-unknown}" >&2
      return 1
      ;;
  esac
  [[ -n $distro_codename ]] || {
    printf 'Could not parse VERSION_CODENAME from %s.\n' "$os_release" >&2
    return 1
  }
  return 0
}

# Resolve the APT architecture (amd64 or arm64), preferring apt-config and dpkg before falling back to uname -m.
detect_deb_arch() {
  local arch=''
  if command -v apt-config >/dev/null 2>&1; then
    arch=$(apt-config dump --no-empty --format '%v%n' APT::Architecture 2>/dev/null || true)
  fi
  if [[ -z $arch ]] && command -v dpkg >/dev/null 2>&1; then
    arch=$(dpkg --print-architecture 2>/dev/null || true)
  fi
  if [[ -z $arch ]]; then
    case "$(linux_arch_name)" in
      x86_64) arch=amd64 ;;
      aarch64|arm64) arch=arm64 ;;
    esac
  fi
  case "$arch" in
    amd64|arm64) printf '%s\n' "$arch" ;;
    *)
      printf 'Unsupported Debian or Ubuntu architecture %s. Use amd64 or arm64.\n' "${arch:-unknown}" >&2
      return 1
      ;;
  esac
}

# Require a regular user with a valid home directory that they own.
require_non_root_user() {
  local uid user_name
  uid=${LINUX_CONFIG_EUID_OVERRIDE:-$(id -u)}
  [[ $uid =~ ^[0-9]+$ && $uid -ne 0 ]] || {
    printf 'Run as a regular user. On a new host, create the account with the standalone scripts/bootstrap-user.sh.\n' >&2
    return 1
  }
  [[ -n ${HOME:-} && -d $HOME && $HOME == /* && $HOME != / ]] || {
    printf 'HOME must be an absolute path to an existing directory.\n' >&2
    return 1
  }
  if [[ -z ${LINUX_CONFIG_EUID_OVERRIDE:-} && ! -O $HOME ]]; then
    printf 'HOME must be owned by the current user: %s\n' "$HOME" >&2
    return 1
  fi
  user_name=${LINUX_CONFIG_USER_OVERRIDE:-$(id -un)}
  current_user_name=$user_name
  return 0
}

# Show the target user and warn on common cloud default accounts before the first deployment.
announce_target_user() {
  local repo_dir=$1
  local target_home
  target_home=$(cd -- "$HOME" && pwd -P)
  linux_message info 'Target user %s (HOME: %s)' "$current_user_name" "$target_home"
  case "$current_user_name" in
    ubuntu|debian|admin|ec2-user|azureuser|opc|centos|rocky|almalinux)
      if [[ ! -L "$target_home/.config/fish/functions/linux.fish" ]]; then
        linux_message warning 'This is the first deployment for cloud default account "%s". To deploy under a dedicated account, follow the new host steps in ./linux help.' "$current_user_name"
      fi
      ;;
  esac
}

# Parse aptfile strictly. Reject options, paths, version expressions, and -/+ operators.
read_aptfile() {
  local manifest=$1 line pkg
  apt_packages=()
  [[ -f $manifest && ! -L $manifest && -r $manifest ]] || {
    printf 'Expected a readable regular aptfile: %s\n' "$manifest" >&2
    return 1
  }
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -n $line ]] || continue
    if [[ ! $line =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || [[ $line == *- || $line == *+ ]]; then
      printf 'Invalid package name or operator in aptfile: %s\n' "$line" >&2
      return 1
    fi
    for pkg in "${apt_packages[@]+"${apt_packages[@]}"}"; do
      if [[ $pkg == "$line" ]]; then
        printf 'Duplicate package in aptfile: %s\n' "$line" >&2
        return 1
      fi
    done
    apt_packages+=("$line")
  done < "$manifest"
  [[ ${#apt_packages[@]} -gt 0 ]] || {
    printf 'No packages declared in aptfile: %s\n' "$manifest" >&2
    return 1
  }
}

# Read directly declared brew and cask names to check for overlap with aptfile.
read_brewfile_names() {
  local manifest=$1 line name other trusted
  local declaration="^[[:space:]]*(brew|cask)[[:space:]]+([\"'])([a-z0-9][a-z0-9@._+/-]*)([\"'])([[:space:]]*,[[:space:]]*trusted:[[:space:]]*true)?[[:space:]]*$"
  brew_declared_names=()
  [[ -f $manifest && ! -L $manifest && -r $manifest ]] || {
    printf 'Expected a readable regular brewfile: %s\n' "$manifest" >&2
    return 1
  }
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    [[ $line =~ ^[[:space:]]*$ ]] && continue
    if [[ ! $line =~ $declaration || ${BASH_REMATCH[2]} != "${BASH_REMATCH[4]}" ]]; then
      printf 'Invalid declaration in brewfile: %s\n' "$line" >&2
      return 1
    fi
    name=${BASH_REMATCH[3]}
    trusted=${BASH_REMATCH[5]:-}
    if [[ ! $name =~ ^([a-z0-9][a-z0-9_.-]*/[a-z0-9][a-z0-9_.-]*/)?[a-z0-9][a-z0-9@._+-]*$ ]]; then
      printf 'Invalid package name or path in brewfile: %s\n' "$name" >&2
      return 1
    fi
    if [[ -n $trusted && $name != */*/* ]]; then
      printf 'Only fully-qualified tap packages may use trusted: true in brewfile: %s\n' "$name" >&2
      return 1
    fi
    name=${name##*/}
    for other in "${brew_declared_names[@]+"${brew_declared_names[@]}"}"; do
      if [[ $other == "$name" ]]; then
        printf 'Duplicate package in brewfile: %s\n' "$name" >&2
        return 1
      fi
    done
    brew_declared_names+=("$name")
  done < "$manifest"
  [[ ${#brew_declared_names[@]} -gt 0 ]] || {
    printf 'No formulae or casks declared in brewfile: %s\n' "$manifest" >&2
    return 1
  }
}

# Require distinct package names across aptfile and brewfile to prevent duplicate installation.
check_manifest_disjoint() {
  local apt_manifest=$1 brew_manifest=$2 apt_pkg brew_pkg
  read_aptfile "$apt_manifest" || return 1
  read_brewfile_names "$brew_manifest" || return 1
  for apt_pkg in "${apt_packages[@]}"; do
    for brew_pkg in "${brew_declared_names[@]}"; do
      if [[ $apt_pkg == "$brew_pkg" ]]; then
        printf 'Manifest conflict: %s is declared in both aptfile and brewfile. Keep one declaration.\n' "$apt_pkg" >&2
        return 1
      fi
    done
  done
}

# Lock the home directory directly on Linux so all commands share one lock and avoid predictable symlinks in /tmp.
acquire_user_lock() {
  local lock_name=$1
  command -v flock >/dev/null || { printf 'flock is missing. Check util-linux.\n' >&2; return 1; }
  exec 9<"$HOME"
  if ! flock -n 9; then
    printf 'Could not acquire the user lock (%s). Check for another deployment in progress.\n' "$lock_name" >&2
    return 1
  fi
}
