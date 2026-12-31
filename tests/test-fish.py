#!/usr/bin/env python3
"""Exercise real Fish with temporary paths containing spaces and symlinks."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
fish = shutil.which("fish")
if not fish:
    print("Skipping Fish tests. Fish is not installed.")
    raise SystemExit(0)

with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
    base = Path(tmp).resolve()
    repo, home, tools = base / "test repo", base / "test home", base / "bin"
    config = repo / "dotfiles/fish/.config/fish"
    shutil.copytree(root / "dotfiles/fish/.config/fish", config)
    shutil.copy(root / "linux", repo)
    local = home / ".config/fish"
    local.mkdir(parents=True)
    tools.mkdir()
    (home / ".local/bin").mkdir(parents=True)
    env = dict(HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"), TMPDIR=str(base),
               PATH=str(tools), TERM="dumb", LC_ALL="C", CONFIG=str(config), TOOLS=str(tools))
    for tool in ("bash", "dirname", "cat", "mktemp", "rm", "uname"):
        (tools / tool).symlink_to(shutil.which(tool))

    def execute(*args):
        result = subprocess.run([fish, "--no-config", *args], env=env, cwd=base,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True)
        if result.returncode:
            raise AssertionError((args, result.returncode, result.stdout, result.stderr))
        return result.stdout.strip()

    def stub(name, body):
        file = tools / name
        file.write_text("#!/bin/sh\n" + body + "\n")
        file.chmod(0o755)

    version = execute("-c", "echo $version")
    if int(version.split(".")[0]) < 4:
        print("Skipping Fish tests. Fish 4+ is required.")
        raise SystemExit(0)
    for path in config.rglob("*.fish"):
        execute("-n", str(path))
    # Avoid loading any Linuxbrew installation on the test host.
    init = config / "config.fish"
    init.write_text(init.read_text().replace("/home/linuxbrew/.linuxbrew/bin/brew", "$TOOLS/brew"))
    for part in ("functions", "completions", "config.fish"):
        (local / part).symlink_to(config / part)
    (local / "config.local.fish").write_text("set -g local_loaded yes\n")
    load = 'source "$HOME/.config/fish/config.fish"; '
    assert execute("-c", load + 'echo $PATH[1]; set -q local_loaded; and exit 1; exit 0') == str(home / ".local/bin")
    execute("-i", "-c", load + """
        for alias_name in v vi vim cat l ls ll la lt
            string match -rq '(nvim|bat -pp|eza)' (functions $alias_name); and exit 2
        end
        test "$local_loaded" = yes
    """)
    entry = 'source "$HOME/.config/fish/functions/linux.fish"; '
    assert "bootstrap-user" in execute("-c", entry + "linux help")
    (repo / "linux").write_text('printf "<%s>" "$@"\n')
    assert execute("-c", entry + 'linux switch "a b"') == "<switch><a b>"
    def completions(cmd):
        text = execute("-c", 'source "$CONFIG/completions/linux.fish"; complete -C "linux ' + cmd + '"')
        return {line.split("\t")[0] for line in text.splitlines()}

    (base / "login.pub").touch()
    assert "rex-install" in completions("")
    assert completions("stow ") == {"--simulate"}
    assert completions("rex-install ") == {"--user"}
    assert completions("apt ") == {"--install-only"}
    assert completions("brew ") == {"list", "update", "upgrade", "install"}
    assert completions("bootstrap-user ops ") == {"--authorized-keys"}
    assert completions("bootstrap-user ops --authorized-keys log") == {"login.pub"}
    for cmd in ("", "bootstrap-user ", "bootstrap-user ops --authorized-keys login.pub ", "brew "):
        assert "login.pub" not in completions(cmd)
    for tool in ("eza", "nvim", "bat"):
        stub(tool, 'echo "$0 $*"')
    for tool in ("zoxide", "fzf"):
        stub(tool, 'echo "set -g loaded_' + tool + ' yes"')
    execute("-i", "-c", load + """
        for alias_name in v vi vim cat l ls ll la lt
            functions -q $alias_name; or exit 3
        end
        test "$EDITOR" = nvim; and test "$VISUAL" = nvim; and test "$SUDO_EDITOR" = "$TOOLS/nvim"
        and test "$loaded_fzf$loaded_zoxide" = yesyes
        and string match -q '*bat -pp sample' (cat sample)
    """)
    (tools / "bat").unlink()
    stub("batcat", 'echo "$0 $*"')
    execute("-i", "-c", load + """
        string match -q '*batcat sample' (bat sample)
        and string match -q '*batcat -pp sample' (cat sample)
    """)
    stub("yazi", 'printf %s "$HOME" >"${2#--cwd-file=}"\necho "${2#--cwd-file=}" >"$HOME/called"\nexit 17')
    y = 'source "$CONFIG/functions/y.fish"; y example; echo $status $PWD'
    assert execute("-c", y) == "17 " + str(home)
    called = home / "called"
    assert not Path(called.read_text().strip()).exists()
    called.unlink()
    (tools / "mktemp").unlink()
    stub("mktemp", "exit 23")
    assert execute("-c", y) == "23 " + str(base)
    assert not called.exists()
    print(f"Passed Fish {version} syntax, entry point, completion, alias, and Yazi directory switching tests")
