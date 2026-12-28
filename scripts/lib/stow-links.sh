#!/usr/bin/env bash
# Normalize paths, verify missing paths, and fingerprint files for Stow deployment and relocation.
# Support GNU stat -c on Linux and BSD stat -f for local macOS tests.

_is_gnu_stat() {
  if [[ -z ${_cached_gnu_stat:-} ]]; then
    if stat --version >/dev/null 2>&1; then
      _cached_gnu_stat=1
    else
      _cached_gnu_stat=0
    fi
  fi
  [[ $_cached_gnu_stat == 1 ]]
}

stat_device_probe() {
  if _is_gnu_stat; then
    LC_ALL=C stat -c '%d' -- "$1"
  else
    LC_ALL=C stat -f '%d' -- "$1"
  fi
}

stat_file_meta() {
  if _is_gnu_stat; then
    stat -c '%d:%i:%s:%Y:%f' -- "$1"
  else
    stat -f '%d:%i:%z:%m:%p' -- "$1"
  fi
}

stat_dir_meta() {
  if _is_gnu_stat; then
    stat -c '%d:%i:%f' -- "$@"
  else
    stat -f '%d:%i:%p' -- "$@"
  fi
}

# Preserve trailing newlines in raw link values so command substitution cannot turn a mismatch into a match.
read_raw_link() {
  local value
  value=$(readlink -- "$1" && printf '.') || return 1
  raw_link=${value%.}
  raw_link=${raw_link%$'\n'}
}

# Normalize one path component at a time even for missing sources. Never traverse symlinked parents.
normalize_link() {
  local item=$1 destination=$2 remaining component normalized=''
  case "$destination" in
    /*) remaining=${destination#/} ;;
    *) remaining="${item%/*}/$destination"; remaining=${remaining#/} ;;
  esac
  while :; do
    if [[ -L $normalized || ( -e $normalized && ( ! -d $normalized || ! -x $normalized ) ) ]]; then return 1; fi
    component=${remaining%%/*}
    case "$component" in
      ''|.) ;;
      ..) normalized=${normalized%/*} ;;
      *) normalized="$normalized/$component" ;;
    esac
    [[ $remaining == */* ]] || break
    remaining=${remaining#*/}
  done
  normalized_link=${normalized:-/}
}

resolve_link() {
  read_raw_link "$1" || return 1
  normalize_link "$1" "$raw_link"
}

# Both -e and -L can be false on lookup errors such as EACCES, ENOTDIR, or ELOOP.
# Claim an old repository link only after checking each parent is traversable and the first missing component returns ENOENT.
confirmed_missing() {
  local remaining=${1#/} path='' component error
  [[ $1 == /* ]] || return 1
  while [[ -n $remaining ]]; do
    component=${remaining%%/*}
    case "$component" in ''|.|..) return 1 ;; esac
    path="$path/$component"
    [[ ! -L $path ]] || return 1
    if [[ ! -e $path ]]; then
      if error=$(stat_device_probe "$path" 2>&1); then return 1; fi
      [[ $error == *': No such file or directory'* ]]
      return
    fi
    [[ -d $path && -x $path && $remaining == */* ]] || return 1
    remaining=${remaining#*/}
  done
  return 1
}

# Match Stow by computing the source relative to the target's parent. Inputs are verified absolute paths.
relative_source() {
  local parent=${1%/*} source=$2
  parent=${parent#/}
  source=${source#/}
  while [[ -n $parent && -n $source && ${parent%%/*} == "${source%%/*}" ]]; do
    if [[ $parent == */* ]]; then parent=${parent#*/}; else parent=''; fi
    if [[ $source == */* ]]; then source=${source#*/}; else source=''; fi
  done
  planned_link=''
  while [[ -n $parent ]]; do
    planned_link="${planned_link}../"
    if [[ $parent == */* ]]; then parent=${parent#*/}; else parent=''; fi
  done
  planned_link="$planned_link$source"
}

# Use file metadata and checksums to detect replacement or edits between planning and backup.
fingerprint() {
  stat_file_meta "$1" || return 1
  cksum < "$1" || return 1
}

# Require real parent directories even for links already owned by this repository.
check_parents() {
  local parent=${1%/*}
  [[ $1 == "$target_dir/"* && -d $target_dir && ! -L $target_dir ]] || return 1
  while [[ $parent != "$target_dir" ]]; do
    if [[ -L $parent ]]; then
      printf 'Conflict: parent directory is a symlink: %s -> %s\n' "$parent" "$(readlink -- "$parent")" >&2
      return 1
    elif [[ -e $parent && ! -d $parent ]]; then
      printf 'Conflict: parent path is not a directory: %s\n' "$parent" >&2
      return 1
    fi
    parent=${parent%/*}
  done
}

parent_state() {
  local parent=${1%/*}
  local directories=()
  check_parents "$1" || return 1
  while :; do
    directories+=("$parent")
    [[ $parent != "$target_dir" ]] || break
    parent=${parent%/*}
  done
  stat_dir_meta "${directories[@]}"
}

# Move and link without overwriting. GNU -T prevents treating a directory created in a race as the destination.
safe_move_no_clobber() {
  if _is_gnu_stat; then
    mv -nT -- "$1" "$2"
  else
    mv -n -- "$1" "$2"
  fi
}

safe_symlink_no_replace() {
  if _is_gnu_stat; then
    ln -sT -- "$1" "$2"
  else
    ln -s -n -- "$1" "$2"
  fi
}
