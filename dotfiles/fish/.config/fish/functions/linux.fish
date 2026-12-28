# Resolve the real function file path to support symlinks, moved checkouts, and paths with spaces.
set -l source_file (path resolve (status filename))
set -l workspace (path resolve (path dirname "$source_file")/../../../../..)
function linux --inherit-variable workspace --description 'Manage Linux server configuration'
    command bash "$workspace/linux" $argv
end
