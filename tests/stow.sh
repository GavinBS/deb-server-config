#!/bin/bash
source "$(dirname -- "$0")/assertions.sh"
if ! command -v stow >/dev/null; then
  printf 'Skipping live deployment tests. GNU Stow is required.\n'
  exit 0
fi
stow --version | grep -i 'GNU Stow'
deploy() { "$repo/deb" stow "$@"; }
stub date <<'STUB'
#!/bin/bash
echo 20260101-010203
STUB
# Expose only the tools used by the early stage. Leave system Stow off PATH.
minimal="$sandbox/early-bin"
mkdir "$minimal"
for tool in bash dirname uname id flock date find stat readlink cksum ln; do
  ln -s "$(command -v "$tool")" "$minimal/$tool"
done
relocate_only() {
  local PATH=$minimal
  if command -v stow >/dev/null; then fail 'Stow is still on PATH in the early stage'; fi
  deploy --internal-relocate-only
}
gitfile="$HOME/.gitconfig"
backup="$gitfile.bak-20260101-010203"
fishdir="$HOME/.config/fish"
mkdir -p "$fishdir"
echo original >"$gitfile"
echo existing >"$backup"
echo local >"$fishdir/config.local.fish"
echo secret >"$repo/dotfiles/codex/.codex/auth.json"
reject deploy
contains "$out" 'Undeclared'
rm "$repo/dotfiles/codex/.codex/auth.json"
for file in "$HOME/.stowrc" "$HOME/.stow-global-ignore" "$repo/.stowrc" "$repo/dotfiles/git/.stow-local-ignore"; do
  touch "$file"
  reject deploy
  rm "$file"
done
ln -s missing "$repo/dotfiles/git/hidden"
reject deploy
rm "$repo/dotfiles/git/hidden"
reject deploy --simulate --simulate
reject deploy --internal-relocate-only --internal-relocate-only
reject deploy --unknown
touch "$repo/dotfiles/nvim/.config/nvim/lazy-lock.json"
: >"$log"
snapshot() {
  find "$HOME" "$TMPDIR" "$repo" -print | sort
  find "$HOME" "$TMPDIR" "$repo" -type f -exec cksum {} + | sort
}
before=$(snapshot)
ok deploy --simulate
contains "$out" 'BACKUP'
contains "$out" "$backup.1"
[[ $before == "$(snapshot)" && ! -s $log ]] || fail 'Simulation wrote files or acquired the lock'
ok relocate_only
[[ $before == "$(snapshot)" ]] || fail 'The early stage wrote to an ordinary target'
ok deploy
contains "$backup.1" original
contains "$backup" existing
contains "$fishdir/config.local.fish" local
[[ ! -L $HOME/.config/nvim/lazy-lock.json && ! -L $fishdir ]] || fail 'Stow linked an excluded file or folded a directory'
ok deploy
contains "$out" 'Backups retained: 0'
source "$repo/scripts/lib/stow-packages.sh"
verify_all() {
  local pkg f expected path
  for pkg in "${packages[@]}"; do
    select_stow_package "$pkg"
    for f in "${required_configs[@]}"; do
      [[ -L $HOME/$f && $HOME/$f -ef $repo/dotfiles/$pkg/$f ]] || fail "Incorrect link: $f"
      # HOME and the checkout share a temporary parent. Compute the canonical link independently from the target depth.
      expected="../${repo##*/}/dotfiles/$pkg/$f"
      path=$f
      while [[ $path == */* ]]; do
        expected="../$expected"
        path=${path#*/}
      done
      [[ $(readlink "$HOME/$f") == "$expected" ]] || fail "Noncanonical relative link: $f"
    done
  done
}
verify_all
old=$repo
repo="$sandbox/new repo"
mv "$old" "$repo"
ok deploy --simulate
contains "$out" RELINK
[[ ! -e $gitfile ]] || fail 'Simulation repaired a link'
mkdir "$old"
reject deploy
rmdir "$old"
# config.fish still identifies the old root. Report parent directory conflicts at the other two entry links as well.
mv "$fishdir/functions" "$sandbox/functions"
ln -s "$sandbox/functions" "$fishdir/functions"
reject deploy
contains "$out" 'parent directory is a symlink'
contains "$out" 'Plan rejected. No files moved and no links deployed.'
[[ ! -e $gitfile && -L $gitfile ]] || fail 'The old link changed after preflight failed'
rm "$fishdir/functions"
mv "$sandbox/functions" "$fishdir/functions"
anchor="$HOME/$deb_anchor"
rm "$anchor"
reject deploy
contains "$out" "Conflict: relocation requires all three Fish entry links to identify the same old or current repository: $anchor"
ln -s "$sandbox/another/dotfiles/fish/$deb_anchor" "$anchor"
reject deploy
contains "$out" 'multiple old'
rm "$anchor"
ln -s "$repo/dotfiles/fish/$deb_anchor" "$anchor"
ok relocate_only
grep '^Relinked: ' "$out" >"$sandbox/repairs"
[[ $(wc -l <"$sandbox/repairs") -eq 20 ]] || fail 'Relocation did not repair every target'
tail -n 3 "$sandbox/repairs" >"$sandbox/last"
for f in "${anchors[@]}"; do
  contains "$sandbox/last" "Relinked: $HOME/$f -> $repo/dotfiles/fish/$f"
done
verify_all
ok deploy
verify_all

# Reject live external links, unowned dangling links, and directory conflicts before any backups.
rm "$gitfile" "$fishdir/config.fish"
echo protect >"$fishdir/config.fish"
for dest in "$backup" "$sandbox/gone"; do
  ln -s "$dest" "$gitfile"
  reject deploy
  [[ -L $gitfile ]] || fail 'External link was modified'
  rm "$gitfile"
done
mkdir "$gitfile"
reject deploy
rmdir "$gitfile"
mv "$fishdir" "$sandbox/saved"
ln -s "$sandbox/saved" "$fishdir"
reject deploy
contains "$out" 'Plan rejected. No files moved and no links deployed.'
rm "$fishdir"
touch "$fishdir"
reject deploy
contains "$out" 'Plan rejected. No files moved and no links deployed.'
rm "$fishdir"
mv "$sandbox/saved" "$fishdir"
contains "$fishdir/config.fish" protect
stub stow <<'STUB'
#!/bin/bash
exit 73
STUB
reject deploy
contains "$out" 'Completed backups: 1'
contains "$out" '/bin/mv -nT'
contains "$out" 'Recovery:'
contains "$fishdir/config.fish.bak-20260101-010203" protect
[[ ! -e $fishdir/config.fish && ! -L $fishdir/config.fish ]] || fail 'Target was overwritten after failure'
printf 'Passed GNU Stow deployment, relocation, preflight, and recovery tests\n'
