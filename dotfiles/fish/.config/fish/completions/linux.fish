# Complete arguments for the current subcommand.
function __linux_candidates
    set -l words (commandline -opc)
    switch (count $words)
        case 1
            printf '%s\n' bootstrap-user switch install apt brew stow rex-install help
        case 2
            switch "$words[2]"
                case apt
                    printf '%s\n' --install-only
                case brew
                    printf '%s\n' list update upgrade install
                case rex-install
                    printf '%s\n' --user
                case stow
                    printf '%s\n' --simulate
            end
        case 3
            if test "$words[2]" = bootstrap-user
                printf '%s\n' --authorized-keys
            end
    end
end

# Use Fish file completion only for the public key path.
function __linux_key_path
    set -l words (commandline -opc)
    test (count $words) -eq 4
    and test "$words[2]" = bootstrap-user
    and test "$words[4]" = --authorized-keys
end
complete -c linux -n 'not __linux_key_path' -f -a '(__linux_candidates)'
