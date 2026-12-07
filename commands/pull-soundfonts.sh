# shellcheck shell=bash
# Copy the appliance's SoundFonts to the laptop, for the offline Sampler
# calibration tool. Read-only on the appliance: it lists files and, with
# --verify, hashes them at the lowest priority. Nothing is written, moved or
# restarted there. The laptop gets <DIR>/<root label>/<relative path>, the layout
# the tool's --root-label arguments expect.
#
# The directories are fixed (the ones the appliance's catalog scans); the only
# input is where to put the copies. Names the appliance reports are checked
# before they touch a local path.

# The roots, in the catalog's order, with the label its preset keys carry.
# $1 system dir, $2 system-sf3 dir, $3 the library dir as a shell expression
# (the appliance resolves it: its personal repo's assets/soundfonts, or nothing).
# One entry per real file, the first found, as the catalog lists them.
mpe_cli_soundfonts_roots_script() {
    cat <<EOS
_mpe_seen=""
_mpe_roots() {
    printf '%s\t%s\n' system '$1' system-sf3 '$2'
    _mpe_lib=$3
    [ -n "\$_mpe_lib" ] && printf '%s\t%s\n' library "\$_mpe_lib"
}
_mpe_fonts() {
    while IFS=\$'\t' read -r _mpe_label _mpe_dir; do
        [ -d "\$_mpe_dir" ] || continue
        while IFS= read -r -d '' _mpe_f; do
            _mpe_real="\$(readlink -f -- "\$_mpe_f")"
            [ -f "\$_mpe_real" ] && [ -r "\$_mpe_real" ] || continue
            case "
\$_mpe_seen
" in
                *"
\$_mpe_real
"*) continue ;;
            esac
            _mpe_seen="\$_mpe_seen
\$_mpe_real"
            printf '%s\t%s\t%s\n' "\$_mpe_label" "\${_mpe_f#"\$_mpe_dir"/}" "\$_mpe_real"
        done < <(find -H "\$_mpe_dir" \( -type f -o -type l \) \( -iname '*.sf2' -o -iname '*.sf3' \) -print0 | LC_ALL=C sort -z)
    done < <(_mpe_roots)
}
EOS
}

# label<TAB>relpath<TAB>real path<TAB>size<TAB>mtime (epoch seconds)
mpe_cli_soundfonts_list_script() {
    mpe_cli_soundfonts_roots_script "$@"
    cat <<'EOS'
_mpe_fonts | while IFS=$'\t' read -r _mpe_label _mpe_rel _mpe_real; do
    printf '%s\t%s\t%s\t%s\t%s\n' "$_mpe_label" "$_mpe_rel" "$_mpe_real" "$(stat -L -c %s -- "$_mpe_real")" "$(stat -L -c %Y -- "$_mpe_real")"
done
EOS
}

# label<TAB>relpath<TAB>sha256, at the lowest CPU priority (the files are large).
mpe_cli_soundfonts_hash_script() {
    mpe_cli_soundfonts_roots_script "$@"
    cat <<'EOS'
_mpe_fonts | while IFS=$'\t' read -r _mpe_label _mpe_rel _mpe_real; do
    printf '%s\t%s\t%s\n' "$_mpe_label" "$_mpe_rel" "$(nice -n 19 sha256sum -- "$_mpe_real" | cut -d' ' -f1)"
done
EOS
}

# The appliance's own roots. paths.sh (sourced by mpe_cli_remote_bash) sets
# MPE_PERSONAL_REPO the way the catalog finds its library.
mpe_cli_soundfonts_remote() {
    local kind="$1"
    local lib='"${MPE_PERSONAL_REPO:+$MPE_PERSONAL_REPO/assets/soundfonts}"'
    mpe_cli_remote_bash "$("mpe_cli_soundfonts_${kind}_script" /usr/share/sounds/sf2 /usr/share/sounds/sf3 "$lib")"
}

# A name from the appliance becomes a local path: only a known label, a plain
# relative path of ordinary characters, and an absolute source are accepted.
mpe_cli_soundfonts_entry_ok() {
    local label="$1" rel="$2" real="$3" size="$4" mtime="$5"
    case "$label" in system | system-sf3 | library) ;; *) return 1 ;; esac
    [[ "$rel" =~ ^[A-Za-z0-9._+\ ()@,=-]+(/[A-Za-z0-9._+\ ()@,=-]+)*$ ]] || return 1
    case "/$rel/" in */../* | */./*) return 1 ;; esac
    [[ "$real" =~ ^/[A-Za-z0-9._+\ ()@,=/-]+$ ]] || return 1
    case "$real/" in */../*) return 1 ;; esac
    [[ "$size" =~ ^[0-9]+$ ]] || return 1
    [[ "$mtime" =~ ^[0-9]+$ ]] || return 1
    return 0
}

cmd_pull_soundfonts() {
    mpe_cli_require_config
    local dest="./soundfonts" list_only=0 verify=0

    while [ $# -gt 0 ]; do
        case "$1" in
            -h | --help)
                echo "Usage: $MPE_CLI_NAME pull-soundfonts [-o DIR] [--list] [--verify]"
                echo "  Copy the appliance's SoundFonts to DIR/<root>/<path> (default ./soundfonts)."
                echo "  Read-only on the appliance. Prints each font's SHA-256."
                echo "  --list     show what would be copied; copy nothing"
                echo "  --verify   also hash the files on the appliance (lowest priority) and compare"
                exit 0
                ;;
            -o | --output)
                shift
                dest="${1:?missing value for --output}"
                ;;
            --list) list_only=1 ;;
            --verify) verify=1 ;;
            *)
                echo "$MPE_CLI_NAME pull-soundfonts: unknown option: $1" >&2
                exit 1
                ;;
        esac
        shift
    done

    local listing
    listing="$(mpe_cli_soundfonts_remote list)" || {
        echo "$MPE_CLI_NAME pull-soundfonts: could not list SoundFonts on $PI_USER@$PI_HOST" >&2
        exit 1
    }
    if [ -z "$listing" ]; then
        echo "$MPE_CLI_NAME pull-soundfonts: the appliance lists no SoundFonts" >&2
        exit 1
    fi

    local label rel real size mtime refused=0 copied=0 kept=0
    local -a names=() sizes=()
    local -A fingerprints=()

    if [ "$list_only" -eq 0 ]; then
        mkdir -p "$dest"
        dest="$(cd "$dest" && pwd)"
    fi

    while IFS=$'\t' read -r label rel real size mtime; do
        if ! mpe_cli_soundfonts_entry_ok "$label" "$rel" "$real" "$size" "$mtime"; then
            echo "$MPE_CLI_NAME pull-soundfonts: refused an entry the appliance reported: ${label}/${rel}" >&2
            refused=$((refused + 1))
            continue
        fi
        if [ "$list_only" -eq 1 ]; then
            printf '%s  %s\n' "$size" "$label/$rel"
            continue
        fi
        local target="$dest/$label/$rel"
        mkdir -p "$(dirname "$target")"
        # Kept only when size AND mtime match what the appliance reports: a copy
        # carries the appliance's mtime, so an edit of equal length (new mtime)
        # is copied again and the fingerprint below is of the file that is here.
        if [ -f "$target" ] && [ "$(stat -c %s "$target")" = "$size" ] && [ "$(stat -c %Y "$target")" = "$mtime" ]; then
            kept=$((kept + 1))
        else
            rm -f "$target.part"
            if ! mpe_cli_scp_from "$real" "$target.part"; then
                rm -f "$target.part"
                echo "$MPE_CLI_NAME pull-soundfonts: copy failed: $label/$rel" >&2
                exit 1
            fi
            touch -d "@$mtime" "$target.part"
            mv "$target.part" "$target"
            copied=$((copied + 1))
            echo "  ✓ $label/$rel" >&2
        fi
        fingerprints["$label/$rel"]="$(sha256sum -- "$target" | cut -d' ' -f1)"
        names+=("$label/$rel")
        sizes+=("$size")
    done <<<"$listing"

    if [ "$list_only" -eq 0 ]; then
        local i
        for i in "${!names[@]}"; do
            printf 'sha256:%s  %s  %s\n' "${fingerprints[${names[$i]}]}" "${sizes[$i]}" "${names[$i]}"
        done
        echo "$MPE_CLI_NAME pull-soundfonts: $copied copied, $kept already here → $dest" >&2
    fi

    if [ "$verify" -eq 1 ] && [ "$list_only" -eq 0 ]; then
        local start end remote_hashes bad=0 ok=0 vlabel vrel vhash
        start="$(date +%s)"
        remote_hashes="$(mpe_cli_soundfonts_remote hash)" || {
            echo "$MPE_CLI_NAME pull-soundfonts: --verify could not hash on the appliance" >&2
            exit 1
        }
        end="$(date +%s)"
        while IFS=$'\t' read -r vlabel vrel vhash; do
            [ -n "${fingerprints["$vlabel/$vrel"]+x}" ] || continue
            if [ "${fingerprints["$vlabel/$vrel"]}" = "$vhash" ]; then
                ok=$((ok + 1))
            else
                echo "$MPE_CLI_NAME pull-soundfonts: MISMATCH $vlabel/$vrel (laptop ${fingerprints["$vlabel/$vrel"]:0:12}…, appliance ${vhash:0:12}…)" >&2
                bad=$((bad + 1))
            fi
        done <<<"$remote_hashes"
        echo "$MPE_CLI_NAME pull-soundfonts: Pi hashing took $((end - start)) s" >&2
        if [ "$bad" -ne 0 ] || [ "$ok" -ne "${#names[@]}" ]; then
            echo "$MPE_CLI_NAME pull-soundfonts: verify FAILED ($ok of ${#names[@]} match)" >&2
            exit 1
        fi
        echo "$MPE_CLI_NAME pull-soundfonts: verified $ok of ${#names[@]} against the appliance" >&2
    fi

    if [ "$refused" -ne 0 ]; then
        echo "$MPE_CLI_NAME pull-soundfonts: refused $refused entr$([ "$refused" -eq 1 ] && echo y || echo ies)" >&2
        exit 1
    fi
}
