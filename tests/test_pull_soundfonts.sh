#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016
# `pull-soundfonts` against a stubbed ssh and scp: no appliance is touched.
#
# Two things are exercised for real:
#   - the listing script the command sends to the appliance, run locally against
#     a fixture tree (symlink aliases, nested folders, case, missing roots);
#   - the laptop side (layout, fingerprints, resume, refusal of unsafe names,
#     --verify), with the stubs answering where the appliance would.
# And one property of everything sent over ssh: it is read-only.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail=0

check() {
    local label="$1" expected="$2" got="$3"
    if [ "$got" = "$expected" ]; then
        return
    fi
    echo "FAIL $label: expected '$expected' got '$got'" >&2
    fail=1
}

check_contains() {
    local label="$1" needle="$2" hay="$3"
    case "$hay" in
        *"$needle"*) ;;
        *)
            echo "FAIL $label: '$needle' not in: $hay" >&2
            fail=1
            ;;
    esac
}

check_absent() {
    local label="$1" needle="$2" hay="$3"
    case "$hay" in
        *"$needle"*)
            echo "FAIL $label: '$needle' found in: $hay" >&2
            fail=1
            ;;
    esac
}

# --- the stubs --------------------------------------------------------------
mkdir -p "$work/bin" "$work/pi"
cat > "$work/bin/ssh" <<'STUB'
#!/bin/bash
# Records what it was asked to run, answers from canned files.
script="$(cat)"
{
    echo "ARGS: $*"
    echo "$script"
    echo "-----"
} >> "$STUB_LOG"
case "$script" in
    *sha256sum*) cat "$STUB_HASHES" ;;
    *find*) cat "$STUB_LIST" ;;
    *) echo "stub ssh: unexpected request" >&2; exit 9 ;;
esac
STUB
cat > "$work/bin/scp" <<'STUB'
#!/bin/bash
# scp -i KEY user@host:/path DEST  ->  copy from the fake appliance tree.
remote="${@: -2:1}"
dest="${@: -1}"
path="${remote#*:}"
echo "SCP: $path" >> "$STUB_LOG"
: > "$dest"   # a transfer starts by creating the file; a failed one leaves it behind
cp "$STUB_PI$path" "$dest"
STUB
chmod +x "$work/bin/ssh" "$work/bin/scp"

printf 'PI_USER=tester\nPI_HOST=stub.invalid\nSSH_KEY=%s\n' "$work/key" > "$work/mpe.env"
: > "$work/key"

# --- the fake appliance: three fonts, one alias, one non-font ----------------
pi_sf2="$work/pi/usr/share/sounds/sf2"
pi_sf3="$work/pi/usr/share/sounds/sf3"
pi_lib="$work/pi/lib/assets/soundfonts"
mkdir -p "$pi_sf2" "$pi_sf3" "$pi_lib/deep"
printf 'alpha-font-bytes' > "$pi_sf2/A.sf2"
printf 'bravo-font-bytes-longer' > "$pi_sf3/B.sf3"
printf 'charlie' > "$pi_lib/deep/C.SF2"
printf 'not a font' > "$pi_sf2/readme.txt"
ln -s A.sf2 "$pi_sf2/default-GM.sf2"

hash_of() { sha256sum "$1" | cut -d' ' -f1; }
mtime_of() { stat -c %Y "$1"; }
# the appliance's listing as the stub answers it: label, rel, real, size, mtime
list_line() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$(stat -c %s "$STUB_PI$3")" "$(mtime_of "$STUB_PI$3")"; }

# --- the listing script, for real ---------------------------------------------
source "$ROOT/lib/config.sh"
MPE_CLI_NAME="mpe"
source "$ROOT/commands/pull-soundfonts.sh"

listing="$(bash -c "$(mpe_cli_soundfonts_list_script "$pi_sf2" "$pi_sf3" "'$pi_lib'")")"
check "list: three fonts, alias and text file excluded" "3" "$(printf '%s\n' "$listing" | wc -l | tr -d ' ')"
check_contains "list: system font" "system	A.sf2	$pi_sf2/A.sf2	16	$(mtime_of "$pi_sf2/A.sf2")" "$listing"
check_contains "list: sf3 root has its own label" "system-sf3	B.sf3	$pi_sf3/B.sf3	23" "$listing"
check_contains "list: nested, upper-case suffix, library label" "library	deep/C.SF2	$pi_lib/deep/C.SF2	7" "$listing"
check_absent "list: alias to a listed file is one entry" "default-GM" "$listing"
check_absent "list: non-font" "readme" "$listing"

only_missing="$(bash -c "$(mpe_cli_soundfonts_list_script "$work/nope" "$pi_sf3" "''")" | wc -l | tr -d ' ')"
check "list: a missing root is skipped, an empty library expression too" "1" "$only_missing"

# the alias is dropped only when its target was listed first: alone, it is listed
mkdir -p "$work/alias"
ln -s "$pi_sf2/A.sf2" "$work/alias/Only-Alias.sf2"
alone="$(bash -c "$(mpe_cli_soundfonts_list_script "$work/alias" "$work/nope" "''")")"
check_contains "list: a symlink alone is listed under its own name" "system	Only-Alias.sf2	$pi_sf2/A.sf2	16" "$alone"

# a root that is itself a symlink is followed, as the catalog follows it
mkdir -p "$work/realroot/sub"
printf 'linked' > "$work/realroot/sub/L.sf2"
ln -s realroot "$work/linkroot"
linked="$(bash -c "$(mpe_cli_soundfonts_list_script "$work/linkroot" "$work/nope" "''")")"
check_contains "list: a symlinked root lists its fonts" "system	sub/L.sf2	$work/realroot/sub/L.sf2	6" "$linked"

# --- read-only: nothing sent over ssh writes, deletes or changes state ----------
script="$(mpe_cli_soundfonts_list_script "$pi_sf2" "$pi_sf3" "''")$(mpe_cli_soundfonts_hash_script "$pi_sf2" "$pi_sf3" "''")"
stripped="$(printf '%s' "$script" | sed -E 's#2>/dev/null##g; s#>&2##g; s#>/dev/null##g')"
for bad in ' rm ' ' mv ' ' cp ' ' tee ' ' dd ' ' chmod ' ' chown ' ' mkdir ' ' touch ' ' ln ' 'systemctl' ' kill' 'sed -i' 'truncate' '-delete' '-exec' 'install '; do
    check_absent "read-only: no '$bad'" "$bad" "$stripped"
done
case "$stripped" in
    *'>'*) echo "FAIL read-only: a redirect to a file in: $stripped" >&2; fail=1 ;;
esac
check_contains "hash script runs at the lowest priority" "nice -n 19" "$script"

# --- the command, with the stubs ------------------------------------------------
export STUB_PI="$work/pi" STUB_LOG="$work/log" STUB_LIST="$work/list" STUB_HASHES="$work/hashes"
export MPE_CLI_CONFIG="$work/mpe.env"
export PATH="$work/bin:$PATH"
MPE="$ROOT/bin/mpe"

{
    list_line system A.sf2 /usr/share/sounds/sf2/A.sf2
    list_line system-sf3 B.sf3 /usr/share/sounds/sf3/B.sf3
    list_line library deep/C.SF2 /lib/assets/soundfonts/deep/C.SF2
} > "$work/list"
printf '%s\t%s\t%s\n' \
    system A.sf2 "$(hash_of "$pi_sf2/A.sf2")" \
    system-sf3 B.sf3 "$(hash_of "$pi_sf3/B.sf3")" \
    library deep/C.SF2 "$(hash_of "$pi_lib/deep/C.SF2")" > "$work/hashes"
mkdir -p "$work/pi/lib/assets/soundfonts"

# --list: names only, no copy
: > "$STUB_LOG"
out="$("$MPE" pull-soundfonts --list -o "$work/out0" 2>/dev/null)"
check "--list: no scp" "0" "$(grep -c '^SCP:' "$STUB_LOG")"
check "--list: nothing created" "no" "$([ -e "$work/out0" ] && echo yes || echo no)"
check_contains "--list: names the three fonts" "system-sf3/B.sf3" "$out"

# a pull
: > "$STUB_LOG"
out="$("$MPE" pull-soundfonts -o "$work/out1" 2>"$work/err1")"
rc=$?
check "pull: exit 0" "0" "$rc"
check "pull: layout label/relpath, bytes identical (system)" "$(hash_of "$pi_sf2/A.sf2")" "$(hash_of "$work/out1/system/A.sf2")"
check "pull: layout (sf3 root)" "$(hash_of "$pi_sf3/B.sf3")" "$(hash_of "$work/out1/system-sf3/B.sf3")"
check "pull: layout (nested library)" "$(hash_of "$pi_lib/deep/C.SF2")" "$(hash_of "$work/out1/library/deep/C.SF2")"
check_contains "pull: prints the fingerprint in the tool's format" "sha256:$(hash_of "$pi_sf2/A.sf2")  16  system/A.sf2" "$out"
check_contains "pull: and the nested one" "sha256:$(hash_of "$pi_lib/deep/C.SF2")  7  library/deep/C.SF2" "$out"
check "pull: no half-copied file left" "0" "$(find "$work/out1" -name '*.part' | wc -l | tr -d ' ')"
check "pull: three copies" "3" "$(grep -c '^SCP:' "$STUB_LOG")"
check "pull: one listing call, no hashing on the appliance by default" "0" "$(grep -c 'sha256sum' "$STUB_LOG")"

# resume: same size is kept, a different size is copied again
: > "$STUB_LOG"
printf 'x' > "$work/out1/system/A.sf2"
"$MPE" pull-soundfonts -o "$work/out1" >/dev/null 2>&1
check "resume: only the changed file is copied" "1" "$(grep -c '^SCP:' "$STUB_LOG")"
check "resume: and is right again" "$(hash_of "$pi_sf2/A.sf2")" "$(hash_of "$work/out1/system/A.sf2")"

# same size is not same content: an in-place edit of equal length changes the
# mtime, so the copy is replaced and the printed fingerprint is the new bytes'
: > "$STUB_LOG"
"$MPE" pull-soundfonts -o "$work/out1" >/dev/null 2>&1
check "unchanged: nothing is copied again" "0" "$(grep -c '^SCP:' "$STUB_LOG")"
check "copy keeps the appliance's mtime" "$(mtime_of "$pi_sf2/A.sf2")" "$(mtime_of "$work/out1/system/A.sf2")"
printf 'ALPHA-FONT-BYTES' > "$pi_sf2/A.sf2"
touch -d '@1800000000' "$pi_sf2/A.sf2"
{
    list_line system A.sf2 /usr/share/sounds/sf2/A.sf2
    list_line system-sf3 B.sf3 /usr/share/sounds/sf3/B.sf3
    list_line library deep/C.SF2 /lib/assets/soundfonts/deep/C.SF2
} > "$work/list"
: > "$STUB_LOG"
out="$("$MPE" pull-soundfonts -o "$work/out1" 2>/dev/null)"
check "same size, new mtime: copied again" "1" "$(grep -c '^SCP:' "$STUB_LOG")"
check "same size, new mtime: the laptop has the new bytes" "$(hash_of "$pi_sf2/A.sf2")" "$(hash_of "$work/out1/system/A.sf2")"
check_contains "same size, new mtime: the fingerprint printed is the new bytes'" "sha256:$(hash_of "$pi_sf2/A.sf2")  16  system/A.sf2" "$out"
printf 'alpha-font-bytes' > "$pi_sf2/A.sf2"
touch -d '@1800000001' "$pi_sf2/A.sf2"
{
    list_line system A.sf2 /usr/share/sounds/sf2/A.sf2
    list_line system-sf3 B.sf3 /usr/share/sounds/sf3/B.sf3
    list_line library deep/C.SF2 /lib/assets/soundfonts/deep/C.SF2
} > "$work/list"
"$MPE" pull-soundfonts -o "$work/out1" >/dev/null 2>&1

# --verify: the appliance's own hashes, compared
: > "$STUB_LOG"
out="$("$MPE" pull-soundfonts -o "$work/out1" --verify 2>"$work/err2")"
check "verify: exit 0 when equal" "0" "$?"
check_contains "verify: says so" "verified 3" "$(cat "$work/err2")$out"
check_contains "verify: the appliance hashes at the lowest priority" "nice -n 19" "$(cat "$STUB_LOG")"
check_contains "verify: and reports how long that took" "Pi hashing took" "$(cat "$work/err2")$out"

printf '%s\t%s\t%s\n' system A.sf2 "0000" system-sf3 B.sf3 "$(hash_of "$pi_sf3/B.sf3")" \
    library deep/C.SF2 "$(hash_of "$pi_lib/deep/C.SF2")" > "$work/hashes"
"$MPE" pull-soundfonts -o "$work/out1" --verify >/dev/null 2>"$work/err3"
check "verify: a mismatch fails" "1" "$?"
check_contains "verify: and names the font" "system/A.sf2" "$(cat "$work/err3")"

# unsafe or unknown entries from the appliance are refused, never copied
printf '%s\t%s\t%s\t%s\t%s\n' \
    system A.sf2 /usr/share/sounds/sf2/A.sf2 16 1700000000 \
    system '../escape.sf2' /usr/share/sounds/sf2/A.sf2 16 1700000000 \
    elsewhere X.sf2 /usr/share/sounds/sf2/A.sf2 16 1700000000 \
    system 'a;b.sf2' /usr/share/sounds/sf2/A.sf2 16 1700000000 \
    system 'a b$(x).sf2' /usr/share/sounds/sf2/A.sf2 16 1700000000 \
    system 'rel.sf2' 'relative/path' 16 1700000000 > "$work/list"
: > "$STUB_LOG"
"$MPE" pull-soundfonts -o "$work/out2" >/dev/null 2>"$work/err4"
check "unsafe: exit non-zero" "1" "$?"
check "unsafe: only the good one is copied" "1" "$(grep -c '^SCP:' "$STUB_LOG")"
# '../escape.sf2' under out2/system/ would land in out2/ itself
check "unsafe: nothing escaped the destination" "no" "$([ -e "$work/out2/escape.sf2" ] && echo yes || echo no)"
check "unsafe: the traversal name was never even a part file" "0" "$(find "$work/out2" -name 'escape*' | wc -l | tr -d ' ')"
check_contains "unsafe: says why" "refused 5" "$(cat "$work/err4")"

# no way to point it elsewhere (list is non-empty, so only the option can fail the run)
list_line system A.sf2 /usr/share/sounds/sf2/A.sf2 > "$work/list"
"$MPE" pull-soundfonts -o "$work/out5" --host evil >/dev/null 2>&1
check "no host option" "1" "$?"
"$MPE" pull-soundfonts -o "$work/out5" --path /etc >/dev/null 2>&1
check "no path option" "1" "$?"
check "no option made a copy" "0" "$(find "$work/out5" -type f 2>/dev/null | wc -l | tr -d ' ')"

# the appliance leaving a font out of its hashes is a failed verify, not a pass
printf '%s\t%s\t%s\n' system A.sf2 "$(hash_of "$pi_sf2/A.sf2")" > "$work/hashes"
{
    list_line system A.sf2 /usr/share/sounds/sf2/A.sf2
    list_line system-sf3 B.sf3 /usr/share/sounds/sf3/B.sf3
} > "$work/list"
"$MPE" pull-soundfonts -o "$work/out6" --verify >/dev/null 2>"$work/err5"
check "verify: a font the appliance did not hash fails" "1" "$?"
check_contains "verify: says how many matched" "1 of 2" "$(cat "$work/err5")"

# nothing listed is an error, not a quiet success
: > "$work/list"
"$MPE" pull-soundfonts -o "$work/out3" >/dev/null 2>"$work/err6"
check "empty listing fails" "1" "$?"
check_contains "empty listing says so" "lists no SoundFonts" "$(cat "$work/err6")"

# a file the appliance lists but cannot be copied fails the run, leaves no part file
printf '%s\t%s\t%s\t%s\t%s\n' system Gone.sf2 /usr/share/sounds/sf2/Gone.sf2 5 1700000000 > "$work/list"
"$MPE" pull-soundfonts -o "$work/out4" >/dev/null 2>&1
check "failed copy fails the run" "1" "$?"
check "failed copy leaves no part file" "0" "$(find "$work/out4" -name '*.part' 2>/dev/null | wc -l | tr -d ' ')"

# the consumers' pin: a new subcommand raises the version
"$MPE" version --check 1.3.0 >/dev/null 2>&1
check "version raised for the new subcommand" "0" "$?"

if [ "$fail" -ne 0 ]; then
    exit 1
fi
echo "ok: pull-soundfonts"
