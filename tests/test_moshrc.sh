#!/usr/bin/env bash
# Tests for moshrc, using stub "mosh" and "ssh" commands that run the remote
# command locally. Run with: bash tests/test_moshrc.sh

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

# Stub mosh: parse the words like mosh, log the size of the command, then
# run it locally in place of the server. Stub ssh: log its words before "--" and the host, then run the
# command locally with the same standard input.
mkdir "$work/bin" "$work/home" "$work/tmp"
cat > "$work/bin/mosh" << 'STUB'
#!/bin/bash
# Like mosh: options may come anywhere until the first "--"; the first other
# word is the host and the rest is the command.
words=()
while [ $# -gt 0 ]; do
  case $1 in
  --) shift; break ;;
  -p | --ssh | --predict | --port | --family | --client | --server) shift 2 ;;
  -*) shift ;;
  *) words+=("$1"); shift ;;
  esac
done
words+=("$@")
if [ "${words[1]}" != /bin/bash ] || [ "${words[2]}" != -c ]; then
  printf 'stub mosh: unexpected command: %s\n' "${words[*]:1}" >&2
  exit 2
fi
printf 'mosh %s\n' "${#words[3]}" >> "$STUB_LOG"
exec /bin/bash -c "${words[3]}"
STUB
cat > "$work/bin/ssh" << 'STUB'
#!/bin/bash
words=
while [ "$1" != -- ]; do words="$words $1"; shift; done
printf 'ssh%s host=%s\n' "$words" "$2" >> "$STUB_LOG"
[ -n "$STUB_FAIL_UPLOAD" ] && exit 255
exec /bin/bash -c "$3"
STUB
chmod +x "$work/bin/mosh" "$work/bin/ssh"
export PATH="$work/bin:$PATH" HOME="$work/home" TMPDIR="$work/tmp" STUB_LOG="$work/log"

# 1. Missing ~/.sshrc is an error and mosh is never reached
: > "$work/log"
SSHHOME="$work/empty" bash "$repo/moshrc" host 2> /dev/null
check "missing .sshrc fails" exit_status_is $? 1
check "missing .sshrc does not connect" exit_status_is "$(lines_in "$work/log")" 0

if ! command -v script > /dev/null; then
  echo "skip - script(1) not available, skipping session tests"
  exit $((failures > 0))
fi

# run_session OUTFILE ARGS...: run moshrc on a terminal (the final
# "bash --rcfile" needs one), feeding it $session_input
run_session() {
  local out=$1
  shift
  : > "$work/log"
  printf '%s\n' "$session_input" |
    timeout 30 script -qec "$(printf '%q ' bash "$repo/moshrc" "$@")" /dev/null > "$out"
}
# shellcheck disable=SC2016  # expanded by the shell under test, not here
session_input='echo "rc=$FROMRC conf=$(cat $SSHHOME/.sshrc.d/conf) moshrc=$(test -x $SSHHOME/moshrc && echo x)"; exit'

mkdir -p "$work/ok/.sshrc.d" "$work/big/.sshrc.d"
echo 'FROMRC=yes' | tee "$work/ok/.sshrc" > "$work/big/.sshrc"
echo cfg | tee "$work/ok/.sshrc.d/conf" > "$work/big/.sshrc.d/conf"
head -c 100000 /dev/urandom > "$work/big/.sshrc.d/blob"

# 2. Files arrive, .sshrc is sourced, and the temp dir is cleaned up
SSHHOME="$work/ok" run_session "$work/out2" host
check "files delivered and .sshrc sourced" file_contains 'rc=yes conf=cfg moshrc=x' "$work/out2"
check "mosh only, no upload" test "$(cut -d' ' -f1 "$work/log")" = mosh
check "server temp dir removed" dir_is_empty "$work/tmp"

# 3. Too large for one argument: uploaded with ssh, then a small mosh command
SSHHOME="$work/big" run_session "$work/out3" host
check "oversized: files delivered and .sshrc sourced" file_contains 'rc=yes conf=cfg moshrc=x' "$work/out3"
check "oversized: upload with ssh -T, then mosh" \
  test "$(cut -d' ' -f1 "$work/log" | tr '\n' ' ')$(head -n 1 "$work/log")" = 'ssh mosh ssh -T host=host'
check "oversized: mosh command is small" test "$(sed -n 2p "$work/log" | cut -d' ' -f2)" -lt 4096
check "oversized: server temp dir removed" dir_is_empty "$work/tmp"

# 4. The upload uses mosh's --ssh command and finds the host after options
SSHHOME="$work/big" run_session "$work/out4" -p 60001 --ssh="ssh -p 2222 -o 'User=a b'" --predict never host
check "--ssh: files delivered" file_contains 'rc=yes conf=cfg moshrc=x' "$work/out4"
check "--ssh: command, quoted word and host passed on" file_contains 'ssh -p 2222 -o User=a b -T host=host' "$work/log"

# 5. A "--" of the user's own before the host is not doubled
SSHHOME="$work/ok" run_session "$work/out5a" -- host
check "user --: files delivered" file_contains 'rc=yes conf=cfg moshrc=x' "$work/out5a"
SSHHOME="$work/big" run_session "$work/out5b" --ssh=ssh -- host
check "user --, oversized: files delivered" file_contains 'rc=yes conf=cfg moshrc=x' "$work/out5b"
check "user --, oversized: host found for the upload" file_contains 'ssh -T host=host' "$work/log"

# 6. A failed upload is reported and mosh is not started
: > "$work/log"
SSHHOME="$work/big" STUB_FAIL_UPLOAD=1 bash "$repo/moshrc" host < /dev/null 2> "$work/err5"
check "failed upload fails" exit_status_is $? 1
check "failed upload explains why" file_contains 'failed to upload' "$work/err5"
check "failed upload does not start mosh" exit_status_is "$(grep -c '^mosh' "$work/log")" 0
check "failed upload leaves no local staging dir" dir_is_empty "$work/tmp"

if ((failures)); then echo "$failures test(s) failed"; exit 1; fi
echo "all tests passed"
