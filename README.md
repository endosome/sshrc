**sshrc was originally written by Russell Stewart (Russell91), who left GitHub,
and hasn't responded to requests to appoint a new maintainer. This is a
maintained continuation of his work.**

## Usage

sshrc works just like ssh, but it also sources the ~/.sshrc on your local computer after logging in remotely.

    $ echo "echo welcome" >> ~/.sshrc
    $ sshrc me@myserver
    welcome

    $ echo "alias ..='cd ..'" >> ~/.sshrc
    $ sshrc me@myserver
    $ type ..
    .. is aliased to `cd ..'

You can use this to set environment variables, define functions, and run post-login commands. It's that simple, and it won't impact other users on the server - even if they use sshrc too. This makes sshrc very useful if you share a server with multiple users and can't edit the server's ~/.bashrc without affecting them, or if you have several servers that you don't want to configure independently.

## Installation

#### OS X

    $ brew install sshrc
    
#### Ubuntu (12.04 or 14.04+)

    $ sudo add-apt-repository ppa:russell-s-stewart/ppa
    $ sudo apt-get update
    $ sudo apt-get install sshrc
    
#### Everything else

    $ wget https://raw.githubusercontent.com/endosome/sshrc/master/sshrc && 
    chmod +x sshrc && 
    sudo mv sshrc /usr/local/bin #or anywhere else on your PATH

## Advanced configuration

Your most import configuration files (e.g. vim, inputrc) may not be bash scripts. Put them in ~/.sshrc.d and sshrc will copy them to a (guaranteed) unique folder in the server's /tmp directory after login. You can find them at `$SSHHOME/.sshrc.d`. You can usually tell programs to load their configuration from the $SSHHOME/.sshrc.d directory by setting the right environment variables. Putting too much data in ~/.sshrc.d will slow down your login times. Normally everything travels inside the ssh command line, which Linux caps at 128KiB for a single argument on both client and server; that fits roughly 95kB of compressed files. A larger payload is uploaded over the standard input of a first ssh connection, and a second connection then logs in; enable `ControlMaster` in your ssh config so you only authenticate once. `SSHRC_MAX_CMD_SIZE` sets the size above which sshrc switches to the upload (default 131072).

### Vim

    $ mkdir -p ~/.sshrc.d
    $ echo ':imap <special> jk <Esc>' >> ~/.sshrc.d/.vimrc
    $ cat << 'EOF' >> ~/.sshrc
    export VIMINIT="let \$MYVIMRC='$SSHHOME/.sshrc.d/.vimrc' | source \$MYVIMRC"
    EOF
    $ sshrc me@myserver
    $ vim # jk -> normal mode will work

If you want to load your .vim folder as well, you can 1) put the .vim folder in ~/.sshrc.d, 2) move your .vimrc into the .vim folder, 3) edit the path above to reflect the new .vimrc location, and 4) add the following lines at the top of the moved .vimrc, which will notify vim of the .vim folder location:

    " set default 'runtimepath' (without ~/.vim folders)
    let &runtimepath = printf('%s/vimfiles,%s,%s/vimfiles/after', $VIM, $VIMRUNTIME, $VIM)
    " what is the name of the directory containing this file?
    let s:portable = expand('<sfile>:p:h')
    " add the directory to 'runtimepath'
    let &runtimepath = printf('%s,%s,%s/after', s:portable, &runtimepath, s:portable)

### Tmux

Link `sshrc-tmux.sh` from this repository into `~/.sshrc.d/sshrc-tmux.sh`,
then add this to `~/.sshrc`:

```bash
source "$SSHHOME/.sshrc.d/sshrc-tmux.sh"
export SHELL="$(command -v bash)"
```

Run `tmuxrc` after connecting. The helper retains the shell payload and socket
in `${TMPDIR:-/tmp}/sshrctmuxserver-$UID`, a private directory for each remote
account. Detached sessions survive subsequent SSHRC logins. Set `SSHRC_TMUX_DIR`
to override the path, using a separate directory for each account. Preparation
failures stop before tmux runs; the directory must be owned by the current user
and must not be a symlink. The helper requires Bash and GNU coreutils.

`tmux` continues to use the host's own server. To wrap plain `tmux` too, add
`function tmux() { tmuxrc "$@"; }` to your `.sshrc`; `command tmux` bypasses it.
Calls inside wrapped panes pass through to the current server.

If `.sshrc.d/sshrc_tmux.conf` is present, the helper passes it to tmux with `-f`.
That configuration should load the host's config itself if desired.

Older README examples used a shared directory such as `/tmp/russelltmuxserver`,
which fails when a different account owns it. Existing sessions stay on their
old socket; their owner can attach with
`command tmux -S /tmp/russelltmuxserver/tmuxserver attach` (adjust the path if
customized). The helper's new socket starts a separate server.

### Specializing .sshrc to individual servers

You may have different configurations for different servers. I recommend the following structure for your ~/.sshrc control flow:

    if [ $(hostname | grep server1 | wc -l) == 1 ]; then
        echo 'server1'
    fi
    if [ $(hostname | grep server2 | wc -l) == 1 ]; then
        echo 'server2'
    fi

### Tips

* I don't recommend trying to throw your entire .vim folder into ~/.sshrc.d. It will more than likely be too big.

* You can avoid duplication of dotfiles using symlinks (e.g. $ cd ~/.sshrc.d && ln -s ../.tmux.conf .tmux.conf/ ).

* For larger configurations, consider copying files to an obscure folder on the server and using ~/.sshrc to automatically source those configurations on login.

* To enable tab completion in zsh, add `compdef sshrc=ssh` to your .zshrc file:


## Known limitations

* **Your files are visible in process listings.** The contents of `~/.sshrc` and `~/.sshrc.d` usually travel inside the ssh command line, so other users on your machine and on the server may be able to read them via `ps` or `/proc/<pid>/cmdline` while the session starts. Do not put secrets (tokens, passwords, private keys) in them.
* **Size limit.** sshrc sends its files as one command-line argument, which caps them at 128KiB on Linux (about 95kB of compressed files). Above that it uploads them in a separate first ssh connection, so large payloads cost a second login and are left on the server if that login never happens. `moshrc` does the same, uploading with the command given to mosh's `--ssh` (default `ssh`); it hex-encodes the payload, so a single argument holds about 60kB of compressed files. See the note on `SSHRC_MAX_CMD_SIZE` under Advanced configuration.
* **Symlinks are followed.** Files are archived with `tar -h`, so a symlink inside `~/.sshrc.d` sends the file it points to, wherever that is.
* **Temporary files can be left behind.** The server-side directory is removed when your session ends, but a `kill -9` of the session or a lost connection can leave a `.<user>.sshrc.XXXX` directory in the server's temporary directory.
* **ssh option parsing is hand-written.** sshrc has to know which ssh options take a value to find the hostname. It handles bundles such as `-vp 22`, attached values (`-p22`, `-oFoo=bar`) and `--`, but the list of value-taking options (`SSH_VALUE_OPTIONS` in `sshrc`) is fixed. If an ssh option is missing from it, its value will be mistaken for the hostname.
* **Limited testing.** Development happens on Linux with OpenSSH. macOS, other ssh clients, and non-bash login shells on the server are not regularly tested.

## Development

Run the tests with `bash tests/test_sshrc_parse.sh`, `bash tests/test_sshrc.sh` and `bash tests/test_moshrc.sh`. `tests/test_integration.sh` runs sshrc and moshrc against a real ssh and mosh server; it needs a login that works without a prompt, e.g. `SSHRC_TEST_HOST=localhost SSHRC_TEST_KEY=~/.ssh/key bash tests/test_integration.sh` (it skips itself otherwise). Run `bash tests/test_tmux.sh` for the tmux helper. Lint with `shellcheck -x -P SCRIPTDIR sshrc moshrc sshrc-tmux.sh tests/*.sh`.


[sshrc-git]: https://aur.archlinux.org/packages/sshrc-git
