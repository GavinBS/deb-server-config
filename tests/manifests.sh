#!/bin/bash
source "$(dirname -- "$0")/assertions.sh"
source "$repo/scripts/lib/platform.sh"
ok check_manifest_disjoint "$repo/aptfile" "$repo/brewfile"
[[ ${#apt_packages[@]} == 26 && ${#brew_declared_names[@]} == 15 ]] || fail 'Unexpected manifest package counts'
printf '  test.pkg # Example\nlibc6-dev' > apt
printf "brew 'fish'\ncask \"codex\" # Example\nbrew \"example/tools/helper\", trusted: true\n" > brew
ok check_manifest_disjoint apt brew
for bad in 'pkg-' 'pkg+' 'pkg=2' 'pkg/sid' '--help' '+x' 'pkg foo' $'x\nx' '#'; do
  printf '%s\n' "$bad" > invalid
  reject read_aptfile invalid
done
for bad in 'brew "fish"; system("cmd")' 'brew "-x"' 'brew "missing' 'tap "test"' \
           'brew "fish", trusted: true' 'brew "example/tools/fish", trusted: false' \
           $'brew "fish"\ncask "fish"' '#'; do
  printf '%s\n' "$bad" > invalid
  reject read_brewfile_names invalid
done
printf 'fish\n' > apt
reject check_manifest_disjoint apt brew
contains "$out" 'Manifest conflict'
printf 'brew "example/tools/fish", trusted: true\n' > brew
reject check_manifest_disjoint apt brew
contains "$out" 'Manifest conflict'
printf 'Passed manifest parsing and overlap checks\n'
