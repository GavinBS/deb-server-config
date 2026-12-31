# Resolve the real function file path to support symlinks, moved checkouts, and paths with spaces.
set -l source_file (path resolve (status filename))
set -l workspace (path resolve (path dirname "$source_file")/../../../../..)
function deb --inherit-variable workspace --description 'Debian server configuration entry point'
    command bash "$workspace/deb" $argv
end
