#!/bin/bash
# Run offline without inherited deployment settings or dependency installation.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
for file in linux scripts/*.sh scripts/lib/*.sh tests/*.sh; do
  /bin/bash -n "$file"
done
printf 'Passed Bash syntax checks\n'
for suite in manifests bootstrap-user cli-and-switch stow; do
  printf '==> %s\n' "$suite"
  env -i PATH="$PATH" LC_ALL=C /bin/bash "tests/$suite.sh"
done
if command -v python3 >/dev/null && command -v fish >/dev/null; then
  python_bin=$(command -v python3)
  # Bypass the macOS interpreter shim so it cannot launch Xcode in the isolated home.
  if [[ $python_bin == /usr/bin/python3 && -x /Library/Developer/CommandLineTools/usr/bin/python3 ]]; then
    python_bin=/Library/Developer/CommandLineTools/usr/bin/python3
  fi
  fish_home=$(mktemp -d /tmp/linux-fish.XXXXXXXX)
  trap 'rm -rf -- "$fish_home"' EXIT
  env -i HOME="$fish_home" TMPDIR="$fish_home" PATH="$PATH" "$python_bin" -I -B tests/test-fish.py
else
  printf 'Skipping Fish tests. Python 3 and Fish 4+ are required.\n'
fi
