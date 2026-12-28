#!/bin/bash
# Plan all targets before backing up ordinary files and deploying with Stow.
set -euo pipefail
simulate=false
relocate_only=false
for argument in "$@"; do
  case "$argument" in
    --simulate) [[ $simulate == false ]] || exit 2; simulate=true ;;
    --internal-relocate-only) [[ $relocate_only == false ]] || exit 2; relocate_only=true ;;
    *) printf 'Usage: /bin/bash scripts/stow-dotfiles.sh [--simulate]\nInternal switch stage: --internal-relocate-only [--simulate]\n' >&2; exit 2 ;;
  esac
done
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$repo_dir/scripts/lib/platform.sh"
require_linux_host
load_debian_ubuntu_release
require_non_root_user
if [[ $simulate == false && ${LINUX_CONFIG_LOCK_HELD:-} != 1 ]]; then
  acquire_user_lock stow
fi
target_dir=$(cd -- "$HOME" && pwd -P)
[[ -n $target_dir && $target_dir != / ]] || { printf 'Invalid HOME directory.\n' >&2; exit 1; }
[[ -d $repo_dir/dotfiles && ! -L $repo_dir/dotfiles ]] || { printf "Invalid dotfiles directory.\n" >&2; exit 1; }
source "$repo_dir/scripts/lib/stow-packages.sh"
source "$repo_dir/scripts/lib/stow-links.sh"
stow_filters=()

# Stow resource files can inject --adopt, --override, or extra packages.
# Set the working directory and reject implicitly loaded options and filters.
cd -- "$repo_dir"
for resource in "$repo_dir/.stowrc" "$repo_dir/dotfiles/.stowrc" "$HOME/.stowrc" "$HOME/.stow-global-ignore"; do
  if [[ -e $resource || -L $resource ]]; then
    printf 'Refusing implicit Stow settings: %s. Review and set aside manually before deploying.\n' "$resource" >&2
    exit 1
  fi
done

# Keep the plan in memory.
targets=() sources=() actions=() backups=() fingerprints=() raw_links=() parent_states=() link_values=() missing_dirs=()
count=0
conflicts=0

# Require all three Fish entry links to establish one missing old root. Allow a mix of current and old links after partial relocation.
old_root=''
anchor_roots=()
anchor_index=0
for anchor in "${anchors[@]}"; do
  actual=''
  if ! check_parents "$target_dir/$anchor"; then
    # Keep a slot for each failed entry link so later entries keep their indexes.
    anchor_roots[anchor_index]=''
    anchor_index=$((anchor_index + 1))
    conflicts=1
    continue
  fi
  if [[ -L $target_dir/$anchor ]]; then
    if resolve_link "$target_dir/$anchor"; then actual=$normalized_link; fi
  fi
  case "$actual" in
    */dotfiles/fish/"$anchor") candidate=${actual%"/dotfiles/fish/$anchor"} ;;
    *) candidate='' ;;
  esac
  anchor_roots[anchor_index]=$candidate
  anchor_index=$((anchor_index + 1))
  [[ -n $candidate ]] && confirmed_missing "$candidate" || continue
  if [[ -n $old_root && $old_root != "$candidate" ]]; then
    printf 'Conflict: Fish entry links identify multiple old repositories.\n' >&2
    conflicts=1
  else
    old_root=$candidate
  fi
done
if [[ -n $old_root ]]; then
  anchor_index=0
  for anchor in "${anchors[@]}"; do
    candidate=${anchor_roots[anchor_index]}
    if [[ $candidate != "$repo_dir" && $candidate != "$old_root" ]]; then
      printf 'Conflict: relocation requires all three Fish entry links to identify the same old or current repository: %s\n' "$target_dir/$anchor" >&2
      conflicts=1
    fi
    anchor_index=$((anchor_index + 1))
  done
fi
timestamp=$(date '+%Y%m%d-%H%M%S')
for package in "${packages[@]}"; do
  [[ -d $repo_dir/dotfiles/$package && ! -L $repo_dir/dotfiles/$package ]] || {
    printf 'Invalid Stow package directory: %s\n' "$package" >&2; exit 1;
  }
  select_stow_package "$package"
  for required_config in "${required_configs[@]}"; do
    if [[ ! -f $repo_dir/dotfiles/$package/$required_config || -L $repo_dir/dotfiles/$package/$required_config ]]; then
      printf 'Invalid required configuration source: %s/%s\n' "$package" "$required_config" >&2
      exit 1
    fi
  done
  allowed_paths=''
  first_target=$count
  source_scan_complete=false
  while IFS= read -r -d '' source_file; do
    if [[ -z $source_file ]]; then source_scan_complete=true; continue; fi
    relative=${source_file#"$repo_dir/dotfiles/$package/"}
    if [[ -L $source_file ]]; then
      printf 'Unexpected package symlink: %s\n' "$source_file" >&2
      conflicts=1
      continue
    fi
    if [[ -f $source_file ]] && excluded_stow_source "$package" "$relative"; then continue; fi
    case ${source_file##*/} in
      .stow|.stowrc|.stow-local-ignore|.stow-global-ignore)
        printf 'Unexpected Stow control file: %s\n' "$source_file" >&2; conflicts=1; continue ;;
    esac
    declared=false
    for required_config in "${required_configs[@]}"; do
      if [[ ( $relative == "$required_config" && -f $source_file ) ||
            ( $required_config == "$relative/"* && -d $source_file ) ]]; then
        declared=true
        break
      fi
    done
    if [[ $declared != true ]]; then
      printf 'Undeclared configuration source: %s; move it outside this package before deploying.\n' "$source_file" >&2
      conflicts=1; continue
    fi
    # Escape dots, the only regex metacharacters in the allowlist, so Stow matches files and their parent directories literally.
    [[ $relative != *[!a-zA-Z0-9_./-]* ]] || { printf 'Unsupported configuration path: %s\n' "$relative" >&2; exit 1; }
    allowed_paths="${allowed_paths:+$allowed_paths|}${relative//./\\.}"
    [[ ! -d $source_file ]] || continue
    [[ -f $source_file ]] || { printf 'Unsupported Stow source: %s\n' "$source_file" >&2; conflicts=1; continue; }
    for other_package in "${packages[@]}"; do
      if [[ -d $repo_dir/dotfiles/$other_package/$relative ]]; then
        printf 'Conflict: file %s also declared as directory in %s\n' "$source_file" "$other_package" >&2
        conflicts=1
      fi
    done
    target="$target_dir/$relative"
    if ! check_parents "$target"; then conflicts=1; continue; fi
    for ((i=0; i<count; i++)); do
      if [[ ${targets[i]} == "$target" || ${targets[i]} == "$target/"* || $target == "${targets[i]}/"* ]]; then
        printf 'Conflict: overlapping Stow sources: %s and %s\n' "${sources[i]}" "$source_file" >&2
        conflicts=1
      fi
    done
    relative_source "$target" "$source_file"
    action=link backup='' snapshot='' raw='' parents='' missing_dir=''
    if [[ -L $target ]]; then
      read_raw_link "$target" || { conflicts=1; continue; }
      raw=$raw_link
      if normalize_link "$target" "$raw"; then actual=$normalized_link; else actual='(unsafe or unreadable link)'; fi
      if [[ $actual == "$source_file" ]]; then
        if [[ $raw == "$planned_link" ]]; then
          action=keep
        else
          action=canonicalize
          if ! parents=$(parent_state "$target"); then conflicts=1; continue; fi
        fi
      else
        if [[ -n $old_root && $actual == "$old_root/dotfiles/$package/$relative" ]]; then
          missing_dir=$old_root
        fi
        if ! confirmed_missing "$missing_dir"; then
          printf 'Conflict: %s -> %s (resolved: %s)\n' "$target" "$raw" "$actual" >&2
          conflicts=1
          continue
        fi
        action=relink
        if ! parents=$(parent_state "$target"); then conflicts=1; continue; fi
      fi
    elif [[ -f $target ]]; then
      action=backup
      if ! parents=$(parent_state "$target"); then conflicts=1; continue; fi
      if ! snapshot=$(fingerprint "$target"); then
        printf 'Cannot inspect ordinary file: %s\n' "$target" >&2
        conflicts=1
        continue
      fi
      backup="$target.bak-$timestamp"
      suffix=0
      while [[ -e $backup || -L $backup ]]; do
        suffix=$((suffix + 1))
        backup="$target.bak-$timestamp.$suffix"
      done
    elif [[ -e $target ]]; then
      printf 'Conflict: file target is a directory or special file: %s\n' "$target" >&2
      conflicts=1
      continue
    fi
    targets[count]=$target sources[count]=$source_file actions[count]=$action
    backups[count]=$backup fingerprints[count]=$snapshot
    raw_links[count]=$raw parent_states[count]=$parents
    link_values[count]=$planned_link missing_dirs[count]=$missing_dir
    count=$((count + 1))
  done < <(find "$repo_dir/dotfiles/$package" -mindepth 1 -print0 && printf '\0')
  if [[ $source_scan_complete != true || ( $conflicts == 0 && $((count - first_target)) -ne ${#required_configs[@]} ) ]]; then
    printf 'Could not inspect every source in package: %s\n' "$package" >&2
    conflicts=1
  fi
  # Stow adds an end anchor, so the exclusion must match full paths even when they contain newlines.
  stow_filters+=("^(?!(?:$allowed_paths)\z)[\s\S]*")
done
if [[ $conflicts -ne 0 ]]; then
  printf 'Plan rejected. No files moved and no links deployed. Inspect and resolve the conflicts above, then run ./linux stow --simulate again.\n' >&2
  exit 1
fi

printf 'Plan (ordinary directories and unrelated files are retained):\n'
for ((i=0; i<count; i++)); do
  if [[ ${actions[i]} == backup ]]; then
    printf '  BACKUP %s -> %s\n' "${targets[i]}" "${backups[i]}"
  fi
  case "${actions[i]}" in
    keep) printf '  KEEP   %s -> %s\n' "${targets[i]}" "${sources[i]}" ;;
    relink|canonicalize) printf '  RELINK %s -> %s\n' "${targets[i]}" "${sources[i]}" ;;
    *) printf '  LINK   %s -> %s\n' "${targets[i]}" "${sources[i]}" ;;
  esac
done
if [[ $simulate == true ]]; then
  # Stow flags ordinary files as conflicts until they are backed up. Preview the checked plan here
  # without writing to HOME, then run Stow's simulation after backups during deployment.
  printf 'Plan checked; no files moved, directories created or links deployed. Stow simulation runs after backups during a real deployment.\n'
  exit 0
fi
if [[ $relocate_only == false ]]; then
  command -v stow >/dev/null 2>&1 || { printf 'Missing stow: apt-get install stow\n' >&2; exit 1; }
fi

completed=() completed_count=0 pending=-1 deploying=false
relocated=() relocated_count=0 pending_relink=-1
stage='rechecking the plan'
report_exit() {
  local status=$? j index target backup actual
  [[ $status -ne 0 ]] || return 0
  printf 'Stopped while %s (exit %s). No automatic rollback.\n' "$stage" "$status" >&2
  if [[ $pending -ge 0 ]]; then
    printf 'Unconfirmed backup attempt: %s -> %s. Inspect both paths before recovery.\n' "${targets[pending]}" "${backups[pending]}" >&2
  fi
  if [[ $pending_relink -ge 0 ]]; then
    printf 'Unconfirmed relocation attempt: %s\n  Previous raw link: %s\n  Intended new source: %s\n  Intended raw link: %s\n' "${targets[pending_relink]}" "${raw_links[pending_relink]}" "${sources[pending_relink]}" "${link_values[pending_relink]}" >&2
    printf 'Inspect the target and its parent directories before retrying; unlink or relink may have failed. No occupied path is overwritten.\n' >&2
    printf 'After inspecting the parents, a missing target can be repaired without replacing an occupied path:\n  if [[ ! -e %q && ! -L %q ]]; then /bin/ln -sT -- %q %q; fi\n' "${targets[pending_relink]}" "${targets[pending_relink]}" "${link_values[pending_relink]}" "${targets[pending_relink]}" >&2
  fi
  printf 'Completed relocation links: %s\n' "$relocated_count" >&2
  for ((j=0; j<relocated_count; j++)); do
    index=${relocated[j]}
    printf '  %s -> %s\n' "${targets[index]}" "${sources[index]}" >&2
  done
  if [[ $deploying == true ]]; then
    printf 'Stow deployment started; some directories/links may exist. Current new links:\n' >&2
    for ((j=0; j<count; j++)); do
      target=${targets[j]}
      if [[ ${actions[j]} != keep && -L $target ]]; then
        if resolve_link "$target"; then actual=$normalized_link; else actual=''; fi
        [[ $actual != "${sources[j]}" ]] || printf '  %s -> %s\n' "$target" "$actual" >&2
      fi
    done
  else
    printf 'Stow deployment was not started; any completed relocation repairs above remain.\n' >&2
  fi
  printf 'Completed backups: %s\n' "$completed_count" >&2
  for ((j=0; j<completed_count; j++)); do
    index=${completed[j]} target=${targets[index]} backup=${backups[index]}
    printf '  %s\n' "$backup" >&2
    # Print unlink commands only for links verified to point into this repository.
    if [[ -L $target ]]; then
      if resolve_link "$target"; then actual=$normalized_link; else actual=''; fi
      if [[ $actual == "${sources[index]}" ]]; then
        printf '  if [[ -L %q && $(readlink %q) == %q ]]; then /bin/rm -- %q; fi\n' "$target" "$target" "$(readlink "$target")" "$target" >&2
      fi
    fi
    printf '  if [[ ! -e %q && ! -L %q ]]; then /bin/mv -nT -- %q %q; fi\n' "$target" "$target" "$backup" "$target" >&2
  done
  printf 'Recovery: inspect the paths, then run the guarded commands above in Bash/Zsh to restore backups. Occupied targets are not overwritten; inspect any other partial Stow links before retrying.\n' >&2
}
trap report_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

check_target() {
  local index=$1 target snapshot actual raw parents
  target=${targets[index]}
  check_parents "$target" || return 1
  [[ -f ${sources[index]} && ! -L ${sources[index]} ]] || return 1
  case "${actions[index]}" in
    backup)
      [[ ! -L $target && -f $target ]] || return 1
      parents=$(parent_state "$target") || return 1
      [[ $parents == "${parent_states[index]}" ]] || return 1
      snapshot=$(fingerprint "$target") || return 1
      [[ $snapshot == "${fingerprints[index]}" ]] || return 1
      [[ ! -e ${backups[index]} && ! -L ${backups[index]} ]] || return 1
      ;;
    keep)
      [[ -L $target ]] || return 1
      read_raw_link "$target" || return 1
      raw=$raw_link
      [[ $raw == "${raw_links[index]}" ]] || return 1
      resolve_link "$target" || return 1
      actual=$normalized_link
      [[ $actual == "${sources[index]}" ]] || return 1
      ;;
    relink|canonicalize)
      [[ -L $target ]] || return 1
      if [[ ${actions[index]} == relink ]]; then
        confirmed_missing "${missing_dirs[index]}" || return 1
      fi
      read_raw_link "$target" || return 1
      raw=$raw_link
      [[ $raw == "${raw_links[index]}" ]] || return 1
      normalize_link "$target" "$raw" || return 1
      actual=$normalized_link
      # Reuse an approved old source only if the raw link still matches and can be normalized safely.
      if [[ ${actions[index]} == canonicalize ]]; then
        [[ $actual == "${sources[index]}" ]] || return 1
      fi
      parents=$(parent_state "$target") || return 1
      [[ $parents == "${parent_states[index]}" ]] || return 1
      ;;
    link) [[ ! -e $target && ! -L $target ]] || return 1 ;;
  esac
}
recheck_plan() {
  local index
  if [[ -n $old_root ]] && ! confirmed_missing "$old_root"; then
    printf 'Cannot confirm the old repository is absent: %s. Refusing relocation.\n' "$old_root" >&2
    return 1
  fi
  for ((index=0; index<count; index++)); do
    if ! check_target "$index"; then
      printf 'Plan changed or backup path occupied: %s. Re-run to make a new plan.\n' "${targets[index]}" >&2
      return 1
    fi
  done
}
# Recheck all targets before moving anything, then recheck each file before its backup.
recheck_plan
stage='repairing relocated repository links'
# Repair the entry links last to preserve evidence of the old root for retries.
for relocation_pass in ordinary anchors; do
for ((i=0; i<count; i++)); do
  [[ ${actions[i]} == relink || ${actions[i]} == canonicalize ]] || continue
  if is_fish_anchor "${targets[i]#"$target_dir/"}"; then
    [[ $relocation_pass == anchors ]] || continue
  else
    [[ $relocation_pass == ordinary ]] || continue
  fi
  if ! check_target "$i"; then
    printf 'Relocation target or parents changed: %s. Stopping before unlink.\n' "${targets[i]}" >&2
    exit 1
  fi
  pending_relink=$i
  # Avoid rm -f and ln -f. Unlink only declared old links after checking their raw values and parents.
  if ! /bin/rm -- "${targets[i]}"; then exit 1; fi
  parents=$(parent_state "${targets[i]}") || exit 1
  if [[ $parents != "${parent_states[i]}" || -e ${targets[i]} || -L ${targets[i]} ]]; then
    printf 'Relocation target or parents changed after unlink: %s\n' "${targets[i]}" >&2
    exit 1
  fi
  if ! safe_symlink_no_replace "${link_values[i]}" "${targets[i]}"; then exit 1; fi
  parents=$(parent_state "${targets[i]}") || exit 1
  read_raw_link "${targets[i]}" || exit 1
  actual=$raw_link
  if [[ $parents != "${parent_states[i]}" || $actual != "${link_values[i]}" ]]; then
    printf 'Relocation link was not created as planned: %s\n' "${targets[i]}" >&2
    exit 1
  fi
  actions[i]=keep raw_links[i]=${link_values[i]}
  relocated[relocated_count]=$i relocated_count=$((relocated_count + 1)) pending_relink=-1
  printf 'Relinked: %s -> %s\n' "${targets[i]}" "${sources[i]}"
done
done
if [[ $relocate_only == true ]]; then
  printf 'Relocation-only stage completed; ordinary files and missing targets were not deployed.\n'
  exit 0
fi
stage='backing up ordinary files'
for ((i=0; i<count; i++)); do
  [[ ${actions[i]} == backup ]] || continue
  if ! check_target "$i"; then
    printf 'Backup target changed: %s. Stopping before this move.\n' "${targets[i]}" >&2
    exit 1
  fi
  pending=$i
  # Use -n to protect a backup destination that becomes occupied after the check.
  if ! safe_move_no_clobber "${targets[i]}" "${backups[i]}"; then exit 1; fi
  if [[ -e ${targets[i]} || -L ${targets[i]} || -L ${backups[i]} || ! -f ${backups[i]} ]]; then
    printf 'Backup move was not completed as planned.\n' >&2; exit 1
  fi
  snapshot=$(fingerprint "${backups[i]}")
  if [[ $snapshot != "${fingerprints[i]}" ]]; then
    printf 'Backup identity or content changed unexpectedly.\n' >&2; exit 1
  fi
  completed[completed_count]=$i completed_count=$((completed_count + 1)) pending=-1
  actions[i]=link # Keep the original target empty after backup until the link is deployed.
  printf 'Backed up: %s -> %s\n' "${targets[i]}" "${backups[i]}"
done
stage='running Stow simulation after backups'
recheck_plan
# Run Stow per package so another package cannot add the same managed path after preflight.
run_stow_packages() {
  local index
  for ((index=0; index<${#packages[@]}; index++)); do
    stow --dir="$repo_dir/dotfiles" --target="$target_dir" --no-folding \
      "--ignore=${stow_filters[index]}" "$@" --verbose --stow "${packages[index]}" || return
  done
}
if ! run_stow_packages --simulate; then exit 1; fi
stage='deploying Stow links'
recheck_plan
deploying=true
if ! run_stow_packages; then
  exit 1
fi
stage='verifying deployed links'
for ((i=0; i<count; i++)); do
  target=${targets[i]}
  if ! check_parents "$target" || ! resolve_link "$target" ||
     [[ $normalized_link != "${sources[i]}" || -L ${sources[i]} || ! -f $target || ! $target -ef ${sources[i]} ]]; then
    printf 'Missing or incorrect deployed link: %s -> %s\n' "$target" "${sources[i]}" >&2
    exit 1
  fi
done
printf 'Dotfiles deployed. Re-running this script is safe for links owned by this checkout.\n'
printf 'Backups retained: %s\n' "$completed_count"
for ((j=0; j<completed_count; j++)); do
  printf '  %s\n' "${backups[${completed[j]}]}"
done
printf 'Backups are NOT merged automatically. Applications now use the repository configuration.\n'
