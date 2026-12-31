set -g __fish_git_prompt_show_informative_status 1
set -g __fish_git_prompt_showcolorhints 1

if test -x /home/linuxbrew/.linuxbrew/bin/brew
    /home/linuxbrew/.linuxbrew/bin/brew shellenv fish | source
end
fish_add_path --path --move ~/.local/bin ~/.cargo/bin ~/.kiri/bin

if command -q nvim
    set -gx EDITOR nvim
    set -gx VISUAL nvim
    set -gx SUDO_EDITOR (command -v nvim)
end

if status is-interactive
    if command -q nvim
        alias v nvim
        alias vi nvim
        alias vim nvim
    end
    if command -q bat
        alias cat 'bat -pp'
    else if command -q batcat
        alias bat batcat
        alias cat 'batcat -pp'
    end
    if command -q eza
        alias l eza
        alias ls eza
        alias ll 'eza -lh'
        alias la 'eza -lah'
        alias lt 'eza -a --tree --level=2'
    end
    if command -q fzf
        fzf --fish | source
    end
    if command -q zoxide
        zoxide init fish --cmd cd | source
    end

    function __merge_history --on-event fish_prompt
        builtin history merge
    end
    if test -r "$__fish_config_dir/config.local.fish"
        source "$__fish_config_dir/config.local.fish"
    end
    bind ctrl-x,ctrl-e edit_command_buffer
end
