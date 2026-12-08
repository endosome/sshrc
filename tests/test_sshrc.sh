#!/usr/bin/env bash
# Tests for sshrc, using a stub "ssh" that runs the remote command locally.
# Run with: bash tests/test_sshrc.sh

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# check DESCRIPTION COMMAND...: passes if the command succeeds
check() {
  local description=$1
  shift
  if "$@"; then echo "ok   - $description"; else echo "FAIL - $description"; failures=$((failures + 1)); fi
}

exit_status_is() { (($1 == $2)); }
file_contains() { grep -qF -- "$1" "$2"; }
dir_is_empty() { [[ -z $(ls -A "$1") ]]; }
lines_in() { wc -l < "$1" | tr -d ' '; }

# Stub ssh: log each call's size and whether it asked for a terminal, drop
# everything up to and including the host after "--", then run the command
# locally in place of the server, with the same standard input.
mkdir "$work/bin" "$work/home" "$work/tmp"
cat > "$work/bin/ssh" << 'STUB'
#!/bin/bash
tty=no
while [ "$1" != -- ]; do case $1 in -t) tty=yes ;; -T) tty=no ;; esac; shift; done
shift 2
printf '%s %s\n' "$tty" "${#1}" >> "$SSH_STUB_LOG"
[ -n "$SSH_STUB_FAIL_UPLOAD" ] && [ "$tty" = no ] && exit 255
exec /bin/bash -c "$1"
STUB
chmod +x "$work/bin/ssh"
export PATH="$work/bin:$PATH" HOME="$work/home" TMPDIR="$work/tmp" SSH_STUB_LOG="$work/log"

# Files that sshrc sends: .sshrc sets FROMRC, .sshrc.d/conf is plain data
mkdir -p "$work/ok/.sshrc.d"
echo 'FROMRC=yes' > "$work/ok/.sshrc"
echo cfg > "$work/ok/.sshrc.d/conf"

# 1. Missing ~/.sshrc is an error and ssh is never reached
: > "$work/log"
SSHHOME="$work/empty" bash "$repo/sshrc" host 2> /dev/null
check "missing .sshrc fails" exit_status_is $? 1
check "missing .sshrc does not connect" exit_status_is "$(lines_in "$work/log")" 0

if ! command -v script > /dev/null; then
  echo "skip - script(1) not available, skipping session tests"
  exit $((failures > 0))
fi

# run_session OUTFILE ARGS...: run sshrc on a terminal, feeding it $session_input
run_session() {
  local out=$1
  shift
  : > "$work/log"
  printf '%s\n' "$session_input" |
    timeout 30 script -qec "$(printf '%q ' bash "$repo/sshrc" "$@")" /dev/null > "$out"
}
# shellcheck disable=SC2016  # expanded by the shell under test, not here
session_input='echo "rc=$FROMRC conf=$(cat $SSHHOME/.sshrc.d/conf) sshrc=$(test -x $SSHHOME/sshrc && echo x)"; exit'

# 2. One connection: files arrive, .sshrc is sourced, the temp dir is removed
SSHHOME="$work/ok" run_session "$work/out2" host
check "files delivered and .sshrc sourced" file_contains 'rc=yes conf=cfg sshrc=x' "$work/out2"
check "one connection with a terminal" exit_status_is "$(grep -c '^yes' "$work/log")$(lines_in "$work/log")" 11
check "server temp dir removed" dir_is_empty "$work/tmp"

# 3. A command argument arrives exactly as typed
SSHHOME="$work/ok" run_session "$work/out3" host "echo \"a  b\" \$FROMRC '\$HOME'"
# shellcheck disable=SC2016  # a literal $HOME is the expected output
check "command with quotes runs verbatim" file_contains 'a  b yes $HOME' "$work/out3"

# 4. Too large for one argument: uploaded over stdin, then a small login
mkdir -p "$work/big/.sshrc.d"
echo 'FROMRC=yes' > "$work/big/.sshrc"
echo cfg > "$work/big/.sshrc.d/conf"
head -c 150000 /dev/urandom > "$work/big/.sshrc.d/blob"
SSHHOME="$work/big" run_session "$work/out4" host
check "oversized: files delivered and .sshrc sourced" file_contains 'rc=yes conf=cfg sshrc=x' "$work/out4"
check "oversized: upload without a terminal, then login with one" \
  test "$(cut -d' ' -f1 "$work/log" | tr '\n' ' ')" = 'no yes '
check "oversized: login command is small" test "$(sed -n 2p "$work/log" | cut -d' ' -f2)" -lt 4096
check "oversized: server temp dir removed" dir_is_empty "$work/tmp"

# 5. A lowered limit also switches to the upload
SSHHOME="$work/ok" SSHRC_MAX_CMD_SIZE=100 run_session "$work/out5" host
check "lowered limit: files delivered" file_contains 'rc=yes conf=cfg sshrc=x' "$work/out5"
check "lowered limit: two connections" exit_status_is "$(lines_in "$work/log")" 2

# 6. A failed upload is reported and does not log in
: > "$work/log"
SSHHOME="$work/big" SSH_STUB_FAIL_UPLOAD=1 bash "$repo/sshrc" host < /dev/null 2> "$work/err6"
check "failed upload fails" exit_status_is $? 1
check "failed upload explains why" file_contains 'failed to upload' "$work/err6"
check "failed upload does not log in" exit_status_is "$(lines_in "$work/log")" 1
check "failed upload leaves no local staging dir" dir_is_empty "$work/tmp"

if ((failures)); then echo "$failures test(s) failed"; exit 1; fi
echo "all tests passed"
