#!/usr/bin/env bash
# Stow packages and the three Fish entry links used to verify the old repository root.
packages=(fish git nvim yazi opencode codex)
linux_anchor=.config/fish/functions/linux.fish
anchors=(.config/fish/config.fish "$linux_anchor" .config/fish/functions/y.fish)

is_fish_anchor() {
  local anchor
  for anchor in "${anchors[@]}"; do
    [[ $1 != "$anchor" ]] || return 0
  done
  return 1
}

# Select each package's managed files for preflight checks, backups, and Stow filters.
select_stow_package() {
  local package=$1
  # Use one allowlist across planning, backups, and deployment. Keep identity and runtime data out of every package.
  case $package in
    codex) required_configs=(.codex/dev.config.toml) ;;
    yazi) required_configs=(.config/yazi/{init.lua,keymap.toml,package.toml,theme.toml,yazi.toml}) ;;
    fish) required_configs=("${anchors[@]}" .config/fish/completions/linux.fish) ;;
    git) required_configs=(.gitconfig) ;;
    nvim) required_configs=(.config/nvim/{.neoconf.json,init.lua,stylua.toml}
            .config/nvim/lua/config/{autocmds,keymaps,lazy,options}.lua .config/nvim/lua/plugins/example.lua) ;;
    opencode) required_configs=(.config/opencode/cli.json) ;;
    *) printf 'Missing configuration allowlist for package: %s\n' "$package" >&2; return 1 ;;
  esac
}

# Permit local Neovim lockfiles and upstream starter metadata without deploying them.
excluded_stow_source() {
  case "$1:$2" in
    nvim:.config/nvim/nvim-pack-lock.json|nvim:.config/nvim/lazy-lock.json|nvim:.config/nvim/lazyvim.json|\
    nvim:.config/nvim/.gitignore|nvim:.config/nvim/LICENSE|nvim:.config/nvim/README.md)
      return 0 ;;
  esac
  return 1
}
