function y
    set -l tmp (command mktemp -t "yazi-cwd.XXXXXX"); or return $status
    command yazi $argv --cwd-file="$tmp"
    set -l result $status
    if read -lz cwd <"$tmp"; and [ "$cwd" != "$PWD" ]; and test -d "$cwd"
        builtin cd -- "$cwd"
    end
    command rm -f -- "$tmp"
    return $result
end
