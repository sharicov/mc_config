#!/bin/bash
# No "set -e": one failing step must not skip the rest

MC_CONF="$HOME/.config/mc"
MC_DATA="$HOME/.local/share/mc"
mkdir -p "$MC_CONF" "$MC_DATA" "$HOME/bin" "$HOME/.cache"

# Make ~/bin commands (umu-tricks, vhdx-mount, ...) available by name in the shell
if command -v fish >/dev/null; then
    fish -c 'contains -- $HOME/bin $fish_user_paths; or fish_add_path -U $HOME/bin' 2>/dev/null
fi
if [ -f "$HOME/.bashrc" ] && ! grep -qs 'HOME/bin' "$HOME/.bashrc"; then
    printf '\n# added by mc_config.sh\ncase ":$PATH:" in *":$HOME/bin:"*) ;; *) export PATH="$HOME/bin:$PATH" ;; esac\n' >> "$HOME/.bashrc"
fi

# ---------- Let mc's panel follow vhdx-mount (F2 -> M / O / D) ----------
# mc runs F2-menu commands in its own shell and afterwards moves the panel to that
# shell's folder. This prompt hook (active only inside mc) cd's to the folder that
# vhdx-mount leaves in $XDG_RUNTIME_DIR/mc-cd.<uid>.<mc session>.
if command -v fish >/dev/null 2>&1; then
    mkdir -p "$HOME/.config/fish/conf.d"
    cat > "$HOME/.config/fish/conf.d/mc-follow.fish" << 'MC_FOLLOW_FISH_END'
# added by mc_config.sh: inside mc, go to the folder vhdx-mount asked for
if set -q MC_SID
    set -l __mc_dir /tmp
    set -q XDG_RUNTIME_DIR; and set __mc_dir $XDG_RUNTIME_DIR
    set -g __mc_cd_file $__mc_dir/mc-cd.(id -u).$MC_SID
    function __mc_follow --on-event fish_prompt
        if test -f $__mc_cd_file
            read -l d < $__mc_cd_file
            rm -f $__mc_cd_file
            test -d "$d"; and cd "$d"
        end
    end
end
MC_FOLLOW_FISH_END
fi
MC_FOLLOW_SH='
# added by mc_config.sh (mc-follow): inside mc, go to the folder vhdx-mount asked for
if [ -n "$MC_SID" ]; then
    __mc_follow() {
        local f="${XDG_RUNTIME_DIR:-/tmp}/mc-cd.$(id -u).$MC_SID" d
        [ -f "$f" ] || return 0
        d=$(cat "$f"); rm -f "$f"; [ -d "$d" ] && cd "$d"
        return 0
    }
    if [ -n "$ZSH_VERSION" ]; then precmd_functions=(__mc_follow $precmd_functions)
    else PROMPT_COMMAND="__mc_follow${PROMPT_COMMAND:+;$PROMPT_COMMAND}"; fi
fi'
for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ -f "$rc" ] || continue
    grep -qs 'mc-follow' "$rc" || printf '%s\n' "$MC_FOLLOW_SH" >> "$rc"
done

# ---------- umu-run wrapper ----------
echo "[1/8] Creating umu-run wrapper"
cat > "$HOME/bin/umu-run-wrapper" << 'UMU_WRAPPER_END'
#!/bin/bash
LOG="$HOME/.cache/umu-run-wrapper.log"
exec >>"$LOG" 2>&1
echo "=== $(date) : $*"

# mc escapes spaces etc. with backslashes; strip them
CLEAN_PATH=$(echo "$1" | sed 's/\\//g')
CLEAN_PATH=$(realpath "$CLEAN_PATH")

# All games share one prefix (~/Games/umu/umu-default): runtimes are installed once
# and all saves are in one place. Always GE-Proton: opening the prefix with another
# Proton version (e.g. UMU-Proton, when PROTONPATH isn't set) can break installed runtimes.
export GAMEID=umu-default
export PROTONPATH=GE-Proton
export PRESSURE_VESSEL_FILESYSTEMS_RW=/mnt
cd "$(dirname "$CLEAN_PATH")" || exit 1

# Batch files (.bat / .cmd), e.g. GOG DOS games:
#   @start "" /B DOSBox\DOSBox.exe -noconsole -conf game.conf
# "start /B" would let the batch file end at once, and gamescope would close with it.
# So the program line is taken out of the batch file and run directly (from the batch
# file's folder). Batch files without such a line are run with cmd /c.
case "${CLEAN_PATH,,}" in
    *.bat|*.cmd)
        mapfile -t CMD < <(python3 - "$CLEAN_PATH" <<'PY'
import re, shlex, sys
for raw in open(sys.argv[1], encoding="latin-1"):
    line = raw.strip().lstrip("@").strip()
    if not re.search(r"\.(exe|com)\b", line, re.I):
        continue
    if re.match(r"(?i)rem\b|::", line):
        continue
    had_start = bool(re.match(r"(?i)start\b", line))
    if had_start:
        line = line[5:].strip()
    lex = shlex.shlex(line, posix=True)
    lex.whitespace_split = True
    lex.escape = ""                       # backslashes are path separators here
    toks = list(lex)
    workdir = ""
    if had_start:
        if line.startswith('"'):          # start "title" ...
            toks = toks[1:]
        while toks and toks[0].startswith("/"):
            opt = toks.pop(0).lower()
            if opt == "/d" and toks:      # /D <folder>: working directory of the program
                workdir = toks.pop(0).replace("\\", "/")
    if not toks:
        continue
    toks[0] = toks[0].replace("\\", "/")
    print(workdir)                        # first line: working directory ("" = this folder)
    print("\n".join(toks))
    break
PY
)
        WORKDIR=${CMD[0]:-}; CMD=("${CMD[@]:1}")
        if (( ${#CMD[@]} )) && [[ -f "${CMD[0]}" ]]; then
            PROG=$(realpath "${CMD[0]}")
            [[ -n "$WORKDIR" && -d "$WORKDIR" ]] && cd "$WORKDIR"
            echo "batch file: running ${CMD[*]} (in $PWD)"
            exec mangohud umu-run "$PROG" "${CMD[@]:1}"
        fi
        echo "batch file: no program line found, running it with cmd /c"
        exec mangohud umu-run cmd /c "$(basename "$CLEAN_PATH")" ;;
esac

exec mangohud umu-run "$CLEAN_PATH"
UMU_WRAPPER_END
chmod +x "$HOME/bin/umu-run-wrapper"

# gamescope launcher: fullscreen at the monitor's resolution (selection window with several monitors)
cat > "$HOME/bin/umu-gamescope" << 'UMU_GAMESCOPE_END'
#!/bin/bash
# umu-gamescope GAME.exe
# Start a Windows game fullscreen in gamescope at the right monitor's resolution, through
# umu-run-wrapper. Used by mc's Enter on .exe files and F2 -> W.
#
# Monitor choice:
#   - one monitor: its resolution is used, no question
#   - several monitors: a selection window lists them (name, connector, resolution), the
#     primary one on top, then the others, then Cancel. Arrow keys + Enter choose, Esc
#     cancels. Without input, the game starts on the primary monitor after 5 seconds.
#     Primary = GAMESCOPE_PRIMARY from the config file if set; otherwise the monitor
#     marked primary (xrandr, not on Hyprland), otherwise the top-left one (position 0,0).
#     The mouse position is not used.
#     Hyprland opens new windows on the monitor with the mouse pointer, so on Hyprland
#     gamescope is started by Hyprland itself with a window rule for the chosen monitor
#     (Lua API of Hyprland 0.55+, or the classic "exec [monitor X]" on older versions).
#     On other desktops the window opens where the pointer is.
#
# To always use a fixed resolution, or to add gamescope options, create
# ~/.config/umu-gamescope.conf, e.g.:
#   GAMESCOPE_SIZE=2560x1440          # fixed output size (no detection, no selection window)
#   GAMESCOPE_ARGS="-r 60"            # extra gamescope options (here: 60 fps limit)
#   GAMESCOPE_PRIMARY="HISENSE 4K"    # primary monitor: name as shown in the window, or connector
#   GAMESCOPE_HDR=0 or 1              # force HDR off / on (default: auto, see below)
#   GAMESCOPE_WSI=0 or 1              # force gamescope's Vulkan layer off / on
#
# gamescope's Vulkan layer (WSI) is chosen automatically: off on PCs with an NVIDIA GPU,
# where it makes games crash right after their window appears; on otherwise (AMD, Intel),
# where HDR needs it. With the layer off, games still run inside gamescope (through XWayland).
#
# HDR is turned on automatically when the layer is on and the monitor the game opens on
# reports HDR10 in its EDID. On other monitors it stays off.
# Output goes to ~/.cache/gamescope.log (gamescope) and ~/.cache/umu-run-wrapper.log (game).

LOG="$HOME/.cache/gamescope.log"
CONF="$HOME/.config/umu-gamescope.conf"
GAMESCOPE_SIZE=""; GAMESCOPE_ARGS=""; GAMESCOPE_WSI=auto; GAMESCOPE_HDR=auto; GAMESCOPE_PRIMARY=""
DRM="${UMU_DRM_SYS:-/sys/class/drm}"
mon=""      # name of the monitor the game will open on (e.g. DP-1), if known
# shellcheck disable=SC1090
[[ -f "$CONF" ]] && source "$CONF"
mkdir -p "$(dirname "$LOG")"

game="$1"
[[ -e "$game" ]] || game=$(printf '%s' "$game" | sed 's/\\//g')    # mc-escaped names

# ---------- Monitors ----------
# One line per active monitor: "NAME|WxH|X|Y|PRIMARY(0/1)|LABEL", primary first
EDID_NAME_PY='
import sys
d = open(sys.argv[1], "rb").read()[:128]
for o in (54, 72, 90, 108):                          # descriptor blocks
    if d[o:o+3] == b"\0\0\0" and d[o+3] == 0xFC:     # 0xFC = monitor name
        print(d[o+5:o+18].split(b"\n")[0].decode("ascii", "replace").strip()); break
'
edid_name() {   # monitor name stored in the EDID, e.g. "LG ULTRAWIDE"
    local f
    for f in "$DRM"/card*-"$1"/edid; do
        [[ -s "$f" ]] && command -v python3 >/dev/null && python3 -c "$EDID_NAME_PY" "$f" 2>/dev/null && return
    done
}
list_monitors() {
    local line
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null; then
        # "Monitor NAME (ID n):" / "<tab>WxH@rate at XxY" / "make:" / "model:"
        # (Hyprland has no primary monitor; the focused one is NOT used, it follows the mouse)
        hyprctl monitors 2>/dev/null | awk '
            function out() { if (n != "") printf "%s|%s|%s|%s|%d|%s\n", n, r, x, y, f, lbl }
            /^Monitor /                 { out(); n = $2; r = x = y = lbl = ""; f = 0; mk = "" }
            /^[ \t]+[0-9]+x[0-9]+@/     { split($1, a, "@"); r = a[1]; split($3, p, "x"); x = p[1]; y = p[2] }
            /^[ \t]+make: /             { sub(/^[ \t]+make: /, ""); mk = $0 }
            # the model is usually the readable name ("LG ULTRAWIDE"); add the make only when
            # the model is just a code like 0x0A1D (first word of the make, e.g. "BOE 0x0A1D")
            /^[ \t]+model: /            { sub(/^[ \t]+model: /, ""); lbl = $0
                                          if ($0 == "" || $0 ~ /^0x[0-9A-Fa-f]+$/) { split(mk, w, " "); lbl = w[1] " " $0 } }
            END { out() }'
    elif command -v xrandr >/dev/null; then
        # "NAME connected [primary] WxH+X+Y ..."
        xrandr --current 2>/dev/null |
            sed -nE 's/^([^ ]+) connected (primary )?([0-9]+x[0-9]+)\+([0-9]+)\+([0-9]+).*/\1|\3|\4|\5|\2|/p' |
            sed -E 's/\|primary \|$/|1|/; s/\|\|$/|0|/'
    fi | while IFS='|' read -r n r x y p l; do
        [[ "$r" =~ ^[0-9]+x[0-9]+$ ]] || continue
        # name: the monitor's own name from its EDID (e.g. "LG ULTRAWIDE"), else make/model
        e=$(edid_name "$n"); [[ -n "$e" ]] && l=$e
        [[ -n "${l// /}" ]] || l=$n
        printf '%s|%s|%s|%s|%s|%s\n' "$n" "$r" "${x:-0}" "${y:-0}" "${p:-0}" "$l"
    done |
    # primary first; if none is marked, the one at the top-left; the rest left to right
    # (sorted by x, then y)
    sort -t'|' -k5,5nr -k3,3n -k4,4n
}

# ---------- Selection window (arrow keys, Enter, Esc; 5 s countdown) ----------
# Sets PICK to the chosen index, or -1 for Cancel
choose_monitor() {
    local n=${#MON_NAME[@]} sel=0 count=5 key rest i w=0 line rows cols top left title
    local -a items
    # count characters (not bytes) so lines with ↑↓▶ or accented names line up
    local LC_ALL=C.UTF-8 2>/dev/null
    padr() { printf '%s%*s' "$1" "$(( $2 > ${#1} ? $2 - ${#1} : 0 ))" ''; }   # pad to width
    for i in "${!MON_NAME[@]}"; do
        items+=("$(printf '%-22.22s %-10s %s' "${MON_LABEL[$i]}" "${MON_NAME[$i]}" "${MON_SIZE[$i]}")")
    done
    items+=("Cancel")
    for line in "${items[@]}"; do (( ${#line} > w )) && w=${#line}; done
    title=" Start the game on which monitor? "
    (( w + 6 < ${#title} + 4 )) && w=$(( ${#title} - 2 ))
    w=$(( w + 6 ))                               # inner width
    local hint="↑↓ or mouse · Enter/click start · Esc cancel"
    (( w < ${#hint} + 3 )) && w=$(( ${#hint} + 3 ))
    rows=$(tput lines 2>/dev/null || echo 24); cols=$(tput cols 2>/dev/null || echo 80)
    top=$(( (rows - n - 7) / 2 )); (( top < 1 )) && top=1
    left=$(( (cols - w - 2) / 2 )); (( left < 1 )) && left=1

    at()   { printf '\e[%d;%dH' "$(( top + $1 ))" "$left"; }
    hline() { local s; printf -v s '%*s' "$w" ''; printf '%s' "${s// /─}"; }
    draw() {
        local j t pad
        at 0; pad=$(( (w - ${#title}) / 2 ))
        printf '┌%s%s%s┐' "$(printf '%*s' "$pad" '' | sed 's/ /─/g')" "$title" \
            "$(printf '%*s' "$(( w - pad - ${#title} ))" '' | sed 's/ /─/g')"
        for j in "${!items[@]}"; do
            at $(( j + 1 ))
            if (( j == sel )); then
                printf '│ \e[7m ▶ %s\e[0m │' "$(padr "${items[$j]}" $(( w - 5 )))"
            else
                printf '│    %s │' "$(padr "${items[$j]}" $(( w - 5 )))"
            fi
        done
        at $(( ${#items[@]} + 1 )); printf '│%*s│' "$w" ''
        if (( count > 0 )); then
            t="Starting on ${MON_LABEL[0]} in ${count} s"
        else
            t=""
        fi
        at $(( ${#items[@]} + 2 )); printf '│  %s│' "$(padr "${t:0:$(( w - 2 ))}" $(( w - 2 )))"
        at $(( ${#items[@]} + 3 )); printf '│  %s│' "$(padr "$hint" $(( w - 2 )))"
        at $(( ${#items[@]} + 4 )); printf '└%s┘' "$(hline)"
    }

    # mouse: click a line to pick it, wheel moves, hovering highlights (SGR reports)
    local saved_stty; saved_stty=$(stty -g 2>/dev/null)
    stty -echo -icanon 2>/dev/null
    printf '\e[?25l\e[2J\e[?1000h\e[?1003h\e[?1006h'   # hide cursor, clear, mouse on
    restore_tty() { printf '\e[?1006l\e[?1003l\e[?1000l\e[?25h\e[0m\e[2J\e[H'; stty "$saved_stty" 2>/dev/null; }
    trap 'restore_tty; exit 130' INT TERM
    local seq mb mx my mrow
    while :; do
        draw
        if (( count > 0 )); then
            if ! IFS= read -rsn1 -t 1 key; then  # no key within a second
                count=$(( count - 1 ))
                (( count == 0 )) && { PICK=0; break; }
                continue
            fi
        else
            IFS= read -rsn1 key
        fi
        if [[ "$key" == $'\e' ]]; then
            rest=""
            IFS= read -rsn2 -t 0.05 rest
            if [[ "$rest" == '[<' ]]; then         # mouse: ESC [ < button ; x ; y M|m
                seq=""
                while IFS= read -rsn1 -t 0.05 key; do seq+=$key; [[ "$key" == [Mm] ]] && break; done
                IFS=';' read -r mb mx my <<<"${seq%[Mm]}"
                mrow=$(( my - top - 1 ))           # which line of the list
                if (( mx < left || mx > left + w + 1 || mrow < 0 || mrow > n )); then mrow=-1; fi
                case "$mb" in
                    0)  if [[ "$seq" == *M ]] && (( mrow >= 0 )); then   # left click
                            if (( mrow == n )); then PICK=-1; else PICK=$mrow; fi; break
                        fi ;;
                    64) (( sel > 0 )) && sel=$(( sel - 1 )); count=-1 ;;  # wheel up
                    65) (( sel < n )) && sel=$(( sel + 1 )); count=-1 ;;  # wheel down
                    3[2-9]) if (( mrow >= 0 && mrow != sel )); then sel=$mrow; count=-1; fi ;;  # hover
                esac
                continue
            fi
            count=-1                               # any key stops the countdown
            case "$rest" in
                '[A') (( sel > 0 )) && sel=$(( sel - 1 )) ;;
                '[B') (( sel < n )) && sel=$(( sel + 1 )) ;;
                '')   PICK=-1; break ;;
            esac
            continue
        fi
        count=-1
        case "$key" in
            k|K) (( sel > 0 )) && sel=$(( sel - 1 )) ;;
            j|J) (( sel < n )) && sel=$(( sel + 1 )) ;;
            q|Q) PICK=-1; break ;;
            '')  if (( sel == n )); then PICK=-1; else PICK=$sel; fi; break ;;
        esac
    done
    trap - INT TERM
    restore_tty                                    # mouse off, cursor back, clear
}

size=$GAMESCOPE_SIZE
if [[ -z "$size" ]]; then
    MON_NAME=(); MON_SIZE=(); MON_LABEL=(); MON_X=(); MON_Y=()
    while IFS='|' read -r n r x y p l; do
        MON_NAME+=("$n"); MON_SIZE+=("$r"); MON_LABEL+=("$l"); MON_X+=("$x"); MON_Y+=("$y")
    done < <(list_monitors)

    # GAMESCOPE_PRIMARY (name or connector, any letter case) moves that monitor to the top
    if [[ -n "$GAMESCOPE_PRIMARY" ]]; then
        for i in "${!MON_NAME[@]}"; do
            if [[ "${MON_NAME[$i],,}" == "${GAMESCOPE_PRIMARY,,}" || "${MON_LABEL[$i],,}" == "${GAMESCOPE_PRIMARY,,}" ]] && (( i > 0 )); then
                MON_NAME=("${MON_NAME[$i]}" "${MON_NAME[@]:0:$i}" "${MON_NAME[@]:$((i+1))}")
                MON_SIZE=("${MON_SIZE[$i]}" "${MON_SIZE[@]:0:$i}" "${MON_SIZE[@]:$((i+1))}")
                MON_LABEL=("${MON_LABEL[$i]}" "${MON_LABEL[@]:0:$i}" "${MON_LABEL[@]:$((i+1))}")
                MON_X=("${MON_X[$i]}" "${MON_X[@]:0:$i}" "${MON_X[@]:$((i+1))}")
                MON_Y=("${MON_Y[$i]}" "${MON_Y[@]:0:$i}" "${MON_Y[@]:$((i+1))}")
                break
            fi
        done
    fi

    if (( ${#MON_NAME[@]} == 1 )); then
        mon=${MON_NAME[0]}; size=${MON_SIZE[0]}
    elif (( ${#MON_NAME[@]} > 1 )); then
        PICK=0
        [[ -t 0 && -t 1 ]] && choose_monitor        # no terminal: primary monitor
        if (( PICK < 0 )); then
            echo "Cancelled."
            exit 0
        fi
        mon=${MON_NAME[$PICK]}; size=${MON_SIZE[$PICK]}
        echo "Starting on ${MON_LABEL[$PICK]} (${mon}, ${size})"
        PLACE_ON=$mon          # Hyprland: open the game window on this monitor (see below)
    fi
fi
[[ "$size" =~ ^[0-9]+x[0-9]+$ ]] || size=1920x1080     # fallback if detection fails

# Vulkan layer: off with NVIDIA (PCI vendor 0x10de), on with AMD/Intel
has_nvidia() { grep -qsx 0x10de "$DRM"/card*/device/vendor; }
if [[ "$GAMESCOPE_WSI" != 0 && "$GAMESCOPE_WSI" != 1 ]]; then
    if has_nvidia; then GAMESCOPE_WSI=0; else GAMESCOPE_WSI=1; fi
fi

# Does a monitor report HDR10 / HLG? Reads its EDID: a CTA-861 extension block with an
# "HDR static metadata" data block (extended tag 6) listing the PQ (ST 2084) or HLG curve.
monitor_has_hdr() {
    local f
    for f in "$DRM"/card*-"$1"/edid; do
        [[ -s "$f" ]] || continue
        python3 - "$f" <<'PY' && return 0
import sys
d = open(sys.argv[1], 'rb').read()
for i in range(128, len(d) - 127, 128):
    b = d[i:i + 128]
    if b[0] != 0x02:                       # CTA-861 extension
        continue
    p, end = 4, min(b[2], 127)
    while p < end:
        tag, ln = b[p] >> 5, b[p] & 31
        if tag == 7 and ln >= 2 and b[p + 1] == 6 and b[p + 2] & 0x0C:   # PQ or HLG
            sys.exit(0)
        p += 1 + ln
sys.exit(1)
PY
    done
    return 1
}

# HDR: needs the Vulkan layer; then DXVK / Proton offer HDR to the game, and Hyprland
# switches the monitor to HDR while the game is fullscreen
hdr_args=(); hdr_env=()
if [[ "$GAMESCOPE_HDR" != 0 && "$GAMESCOPE_HDR" != 1 ]]; then
    GAMESCOPE_HDR=0
    if [[ "$GAMESCOPE_WSI" == 1 && -n "$mon" ]] && command -v python3 >/dev/null && monitor_has_hdr "$mon"; then
        GAMESCOPE_HDR=1
    fi
fi
if [[ "$GAMESCOPE_HDR" == 1 ]]; then
    if [[ "$GAMESCOPE_WSI" == 0 ]]; then
        echo "HDR is off: it needs gamescope's Vulkan layer, which is off on this PC (NVIDIA)."
    else
        hdr_args=(--hdr-enabled)
        hdr_env=(DXVK_HDR=1 PROTON_ENABLE_HDR=1)
        echo "HDR on${mon:+ (${mon} supports HDR)}"
    fi
fi

echo "=== $(date) : gamescope ${size} ${hdr_args[*]} ${GAMESCOPE_ARGS} (WSI=${GAMESCOPE_WSI}) : $game" >> "$LOG"
# ---------- Start ----------
# The gamescope command goes into a small one-off script, so it can be started either
# directly or by Hyprland (with a window rule for the chosen monitor). It runs detached
# from mc's terminal: no messages over the panels, and the game keeps running if mc closes.
LAUNCH=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/umu-gamescope.XXXXXX")
{
    echo '#!/bin/bash'
    printf 'exec >>%q 2>&1 </dev/null\n' "$LOG"
    echo 'rm -f -- "$0"'
    # shellcheck disable=SC2086
    printf '%q ' exec gamescope -W "${size%x*}" -H "${size#*x}" -f "${hdr_args[@]}" $GAMESCOPE_ARGS -- \
        env ENABLE_GAMESCOPE_WSI="$GAMESCOPE_WSI" "${hdr_env[@]}" "$HOME/bin/umu-run-wrapper" "$game"
    echo
} > "$LAUNCH"
chmod +x "$LAUNCH"

started=0
if [[ -n "${PLACE_ON:-}" && -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null; then
    # Hyprland 0.55+ (Lua): hl.dsp.exec_cmd(cmd, { monitor = "DP-1" })
    out=$(hyprctl dispatch "hl.dsp.exec_cmd([==[$LAUNCH]==], { monitor = \"$PLACE_ON\" })" 2>&1)
    if [[ "$out" == ok* ]]; then
        started=1
    else
        # older Hyprland (hyprlang): exec [monitor DP-1] cmd
        out=$(hyprctl dispatch exec "[monitor $PLACE_ON] $LAUNCH" 2>&1)
        [[ "$out" == ok* ]] && started=1
    fi
    (( started )) || echo "Hyprland didn't accept the monitor rule (${out%%$'\n'*}); starting normally."
fi
(( started )) || setsid -f "$LAUNCH"
UMU_GAMESCOPE_END
chmod +x "$HOME/bin/umu-gamescope"
rm -f "$HOME/.config/umu-gamescope.monitors"   # remembered choices of an older version, no longer used

# Remove helpers from a short-lived per-game-prefix version, if present
rm -f "$HOME/bin/umu-game-prefix" "$HOME/bin/umu-game-runtimes"

# umu-tricks: install winetricks packages into the shared prefix, skipping installed ones
cat > "$HOME/bin/umu-tricks" << 'UMU_TRICKS_END'
#!/bin/bash
# umu-tricks VERB...     Install winetricks packages (e.g. d3dx9 vcrun2022) into the shared
#                        Proton prefix, skipping the ones that are already installed.
# umu-tricks --list      Show what's installed in the prefix.
# umu-tricks --quiet VERB...  Same as the first form, with a one-line summary of installed ones.
#
# The prefix is the one all games share (~/Games/umu/umu-default), always with GE-Proton.
# winetricks records every installed package in winetricks.log inside the prefix; umu
# refuses to run when a package in the list is already installed, so only the missing
# ones are passed on. Output is also logged in ~/.cache/umu-winetricks.log.

PREFIX="${WINEPREFIX:-$HOME/Games/umu/umu-default}"
LOG="$HOME/.cache/umu-winetricks.log"

installed() {
    cat "$PREFIX/winetricks.log" "$PREFIX/pfx/winetricks.log" 2>/dev/null |
        tr -d '\r' | awk 'NF == 1' | sort -u
}

QUIET=0
[[ "${1:-}" == --quiet ]] && { QUIET=1; shift; }

case "${1:-}" in
    -h|--help|"")
        sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -l|--list)
        list=$(installed)
        if [[ -n "$list" ]]; then
            echo "Installed in $PREFIX:"; tr '\n' ' ' <<<"$list" | fold -s -w 78 | sed 's/^/  /'; echo
        else
            echo "Nothing installed with winetricks in $PREFIX yet."
        fi
        exit 0 ;;
esac

have=$(installed)
missing=(); present=()
for v in "$@"; do
    [[ "$v" == -* ]] && continue                  # options like -q are added automatically
    if grep -qxF -- "$v" <<<"$have"; then
        present+=("$v"); (( QUIET )) || echo "  already installed: $v"
    else
        missing+=("$v")
    fi
done
(( QUIET && ${#present[@]} )) && echo "  already installed: ${#present[@]} package(s)"

if (( ${#missing[@]} == 0 )); then
    echo "  nothing to install"
    exit 0
fi

command -v umu-run >/dev/null || { echo "ERROR: umu-run not found (sudo pacman -S umu-launcher)" >&2; exit 1; }
if [[ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
    echo "ERROR: the installers need a graphical session; run this from a terminal on your desktop." >&2
    exit 1
fi

echo "  installing: ${missing[*]}"
mkdir -p "$(dirname "$LOG")"
echo "=== $(date) : winetricks -q ${missing[*]}" >> "$LOG"
env WINEPREFIX="$PREFIX" GAMEID=umu-default PROTONPATH=GE-Proton \
    umu-run winetricks -q "${missing[@]}" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}

# Check against winetricks' own record, not just the exit code
have=$(installed); still=()
for v in "${missing[@]}"; do grep -qxF -- "$v" <<<"$have" || still+=("$v"); done
if (( ${#still[@]} == 0 )); then
    echo "  installed: ${missing[*]}"
    exit 0
fi
echo "  WARNING: not installed: ${still[*]} (winetricks exit code $rc, see $LOG)"
exit 1
UMU_TRICKS_END
chmod +x "$HOME/bin/umu-tricks"

# ---------- vhdx-mount helper ----------
echo "[2/8] Creating vhdx-mount helper"
cat > "$HOME/bin/vhdx-mount" << 'VHDX_MOUNT_END'
#!/bin/bash
# vhdx-mount - mount VHDX/VHD disk images (NTFS) and ISO images, e.g. to run games.
#
#   vhdx-mount FILE          Mount FILE read-only: .vhdx/.vhd at /mnt/vhdx/<name>,
#                            .iso at /mnt/iso/<name> (if it's already mounted, offers
#                            to unmount it)
#   vhdx-mount --rw FILE     Mount read-write (.vhdx/.vhd only; ISOs are always read-only)
#   vhdx-mount -u FILE       Unmount FILE (also accepts the image's folder, or
#                            /mnt/vhdx or /mnt/iso itself = everything in it)
#   vhdx-mount -u --all      Unmount everything under /mnt/vhdx and /mnt/iso
#   vhdx-mount -l            List mounted images
#
# Works for images on local disks and on NAS shares (NFS, CIFS/SMB, even gvfs):
# file locking is turned off (network shares often don't support it), and when
# root can't read the file (NFS root_squash, gvfs), the image is served as your
# own user and root only attaches the block device.

set -u
BASE=/mnt/vhdx          # .vhdx / .vhd
ISO_BASE=/mnt/iso       # .iso
STATE="$HOME/.cache/vhdx-mount"
mkdir -p "$STATE"

ORIG_PWD=$(pwd -P 2>/dev/null)      # where mc's panel was when we were started

# ---------- dialog box (same look as the monitor chooser) ----------
# With a terminal, everything is shown in one centered box: the password prompt,
# progress, and the result. Command output goes to $STATE/last.log instead.
UI=0          # 1 once the box is on screen
CAN_UI=0; [[ -t 0 && -t 1 && -z "${VHDX_NO_UI:-}" && "${TERM:-dumb}" != dumb ]] && CAN_UI=1
UI_TITLE=" Disk image "; UI_HEAD=(); MSGS=()
ui_start() {
    (( CAN_UI && ! UI )) || return 0
    UI=1
    UI_STTY=$(stty -g 2>/dev/null)
    stty -echo -icanon 2>/dev/null       # keys go straight to the box, never echoed
    exec 3>&1 >"$STATE/last.log" 2>&1
    printf '\e[?25l' >&3
    trap 'stty "$UI_STTY" 2>/dev/null; printf "\e[?25h\e[0m\e[2J\e[H" >&3' EXIT
    trap 'exit 130' INT TERM
}
# ui_draw FOOTER LINE... : header lines, a blank line, the given lines, the footer
ui_draw() {
    (( UI )) || return 0
    local foot=$1; shift
    local LC_ALL=C.UTF-8 rows=24 cols=80 sz w=40 top left l out="" t pad i s
    sz=$(stty size 2>/dev/null) && read -r rows cols <<<"$sz"
    local max=$(( cols - 6 )); (( max < 20 )) && max=20
    local -a raw=("${UI_HEAD[@]}") L=()
    (( ${#UI_HEAD[@]} && $# )) && raw+=("")
    raw+=("$@")
    [[ -n "$foot" ]] && raw+=("" "$foot")
    for l in "${raw[@]}"; do                      # wrap long lines (paths, errors)
        while (( ${#l} > max - 4 )); do L+=("${l:0:$(( max - 4 ))}"); l="  ${l:$(( max - 4 ))}"; done
        L+=("$l")
    done
    for l in "${L[@]}"; do (( ${#l} + 4 > w )) && w=$(( ${#l} + 4 )); done
    (( ${#UI_TITLE} + 4 > w )) && w=$(( ${#UI_TITLE} + 4 ))
    top=$(( (rows - ${#L[@]} - 2) / 2 )); (( top < 1 )) && top=1
    left=$(( (cols - w - 2) / 2 )); (( left < 1 )) && left=1
    printf -v s '%*s' "$w" ''; s=${s// /─}
    pad=$(( (w - ${#UI_TITLE}) / 2 ))
    out+=$(printf '\e[2J\e[%d;%dH┌%s%s%s┐' "$top" "$left" "${s:0:pad}" "$UI_TITLE" "${s:0:$(( w - pad - ${#UI_TITLE} ))}")
    i=1
    for l in "${L[@]}"; do
        out+=$(printf '\e[%d;%dH│  %s%*s│' "$(( top + i ))" "$left" "$l" "$(( w - 2 - ${#l} ))" '')
        i=$(( i + 1 ))
    done
    out+=$(printf '\e[%d;%dH└%s┘' "$(( top + i ))" "$left" "$s")
    printf '%s' "$out" >&3
}
# Add lines to the result (multi-line text: one line each, indentation dropped)
say() {
    echo "$*"
    local l
    while IFS= read -r l; do l="${l#"${l%%[![:space:]]*}"}"; MSGS+=("$l"); done <<<"$*"
}
status() { echo "$*"; ui_draw "" "${MSGS[@]}" "$*"; }     # progress line
read_key() {   # one key; Esc sequences (arrows, mouse) are read whole. Sets KEY.
    local rest=""
    IFS= read -rsn1 KEY || KEY=$'\e'
    if [[ "$KEY" == $'\e' ]]; then
        while IFS= read -rsn1 -t 0.03 c; do rest+=$c; done
        [[ -n "$rest" ]] && KEY="seq"
    fi
}
pause() {
    if (( UI )); then
        ui_draw "any key: close" "${MSGS[@]}"
        read_key
    elif [[ -t 0 && -z "${VHDX_NO_PAUSE:-}" ]]; then
        read -rsn1 -p "Press any key to return..." || true
        echo
    fi
}
die()  {
    if (( UI )); then echo "ERROR: $*"; say "✗ $*" >/dev/null; else echo "ERROR: $*" >&2; fi
    pause; exit 1
}
need() { command -v "$1" >/dev/null 2>&1 || die "'$1' not found. Install it: sudo pacman -S $2"; }
confirm() {    # question -> yes?
    if (( UI )); then
        ui_draw "Enter yes · Esc no" "${MSGS[@]}" "$1"
        read_key; [[ "$KEY" == "" || "$KEY" == [yY] ]]
    elif [[ -t 0 ]]; then
        local reply; read -rn1 -p "$1 [y/N] " reply; echo; [[ "$reply" == [yY] ]]
    else
        return 1
    fi
}

# sudo, with the password typed into the box (3 tries; Esc cancels)
ensure_sudo() {   # reason
    sudo -n true 2>/dev/null && return 0
    if (( ! UI )); then sudo -v || die "$1"; return 0; fi
    local pw stars err="" tries=0
    while (( tries < 3 )); do
        pw=""
        while :; do
            printf -v stars '%*s' "${#pw}" ''
            ui_draw "Enter confirm · Esc cancel" "${MSGS[@]}" "Password: ${stars// /*}▏" ${err:+"$err"}
            read_key
            case "$KEY" in
                "")           break ;;
                $'\e')        exit 0 ;;
                seq)          ;;
                $'\x7f'|$'\b') pw=${pw%?} ;;
                *)            pw+=$KEY ;;
            esac
        done
        ui_draw "" "${MSGS[@]}" "Checking..."
        if printf '%s\n' "$pw" | sudo -S -p '' -v 2>/dev/null; then return 0; fi
        tries=$(( tries + 1 )); err="Wrong password, try again."
    done
    die "Wrong password (3 tries)."
}

# ---------- mc: let the panel follow ----------
# mc runs F2-menu commands in its shell and then moves the panel to wherever that
# shell is. A prompt hook (installed by mc_config.sh) cd's to the folder left here.
mc_cd() {
    [[ -n "${MC_SID:-}" && -d "$1" ]] || return 1
    printf '%s\n' "$1" > "${XDG_RUNTIME_DIR:-/tmp}/mc-cd.$(id -u).$MC_SID"
}
inside() { [[ -n "$1" && ( "$ORIG_PWD" == "$1" || "$ORIG_PWD" == "$1"/* ) ]]; }

# Umount a folder. If the only things keeping it busy are this mc (its shell sits
# in the folder), it's let go lazily: mc leaves the folder right after, and the
# disk is detached in the background once the file system is really released.
# Sets LAZY_DEV (device to wait for) or BUSY_BY (who is using it).
try_umount() {
    local mp=$1 pids p anc=" " comm others=""
    LAZY_DEV=""; BUSY_BY=""
    cd / 2>/dev/null
    sudo umount "$mp" 2>/dev/null && return 0
    if command -v fuser >/dev/null; then
        pids=$(sudo fuser -m "$mp" 2>/dev/null)
        p=$$; while [[ -n "$p" && "$p" != 0 && "$p" != 1 ]]; do
            anc+="$p "; p=$(awk '{print $4}' "/proc/$p/stat" 2>/dev/null)
        done
        for p in $pids; do
            [[ "$anc" == *" $p "* ]] && continue
            comm=$(cat "/proc/$p/comm" 2>/dev/null || echo "?")
            others+="${others:+, }$comm ($p)"
        done
        if [[ -z "$others" && -n "$pids" && -n "${MC_SID:-}" ]] && inside "$mp"; then
            LAZY_DEV=$(printf '%b' "$(findmnt -rno SOURCE --mountpoint "$mp" | head -n1)")
            sudo umount -l "$mp" && return 0
            LAZY_DEV=""
        fi
        BUSY_BY=$others
    fi
    return 1
}
dev_free() {   # true once nothing holds the block device (no file system on it any more)
    sudo -n python3 -c 'import os,sys; os.close(os.open(sys.argv[1], os.O_RDONLY | os.O_EXCL))' "$1" 2>/dev/null
}
# Run "$@" in the background once $LAZY_DEV is free (max 10 minutes)
after_release() {
    local dev=$LAZY_DEV
    ( trap '' HUP
      for _ in $(seq 1 1200); do dev_free "$dev" && break; sleep 0.5; done
      "$@"
    ) </dev/null >>"$STATE/background.log" 2>&1 &
    disown 2>/dev/null
}

# Escape a value for qemu's --image-opts (commas are doubled)
optesc() { printf '%s' "${1//,/,,}"; }

save_state() {   # file
    {
        printf 'FILE=%q\n' "$FILE"; printf 'MP=%q\n' "$MP"; printf 'NBD=%q\n' "$NBD"
        printf 'LOOP=%q\n' "$LOOP"; printf 'SERVER_PID=%q\n' "$SERVER_PID"
        printf 'SOCK=%q\n' "$SOCK"; printf 'MODE=%q\n' "$MODE"
    } > "$1"
}
load_state() {
    FILE=""; MP=""; NBD=""; LOOP=""; SERVER_PID=""; SOCK=""; MODE=""
    # shellcheck disable=SC1090
    source "$1"
}

# Release everything recorded in the loaded state. Returns 1 if still in use.
release() {
    LAZY_DEV=""; BUSY_BY=""
    if [[ -n "$MP" ]] && mountpoint -q "$MP"; then
        if ! try_umount "$MP"; then
            say "✗ Still in use: $MP${BUSY_BY:+ (by $BUSY_BY)}
Close the game (and any shell/mc panel inside it) first."
            return 1
        fi
    fi
    [[ -n "$MP" ]] && sudo rmdir "$MP" 2>/dev/null
    if [[ -n "$LAZY_DEV" ]]; then after_release detach_devices; return 0; fi
    detach_devices
}
detach_devices() {
    [[ -n "$LOOP" ]] && sudo losetup -d "$LOOP" 2>/dev/null
    if [[ -n "$NBD" && "$(cat "/sys/block/${NBD##*/}/size" 2>/dev/null)" != "0" ]]; then
        sudo qemu-nbd -d "$NBD" >/dev/null 2>&1
    fi
    [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null
    [[ -n "$SOCK" ]] && rm -f -- "$SOCK"
    return 0
}

unmount_state() {   # state file
    load_state "$1"
    local st=$1 home
    if release; then
        rm -f -- "$st"
        say "✓ Unmounted: $(basename -- "$FILE")"
        # mc's panel was inside: send it back to the image's folder
        if inside "$MP"; then
            home=$(dirname -- "$FILE"); [[ -d "$home" ]] || home=$(dirname -- "$MP")
            mc_cd "$home"
        fi
        return 0
    fi
    return 1
}

# Detach the disk device(s) behind a mount source: /dev/nbdXpY, /dev/nbdX or /dev/loopN
detach_source() {
    local src=$1 nbd="" back
    case "$src" in
        /dev/nbd*)  nbd=${src%%p[0-9]*} ;;
        /dev/loop*) back=$(losetup -nO BACK-FILE "$src" 2>/dev/null | sed 's/[[:space:]]*$//')
                    sudo losetup -d "$src" 2>/dev/null
                    [[ "$back" == /dev/nbd* ]] && nbd=${back%%p[0-9]*} ;;
    esac
    if [[ -n "$nbd" && "$(cat "/sys/block/${nbd##*/}/size" 2>/dev/null)" != "0" ]]; then
        sudo qemu-nbd -d "$nbd" >/dev/null 2>&1
    fi
}

# Unmount EVERYTHING under the given folders (default: /mnt/vhdx and /mnt/iso),
# whether or not vhdx-mount recorded it
under_bases() {   # path base... -> true if path is inside one of the bases
    local p=$1 b; shift
    for b in "$@"; do [[ "$p" == "$b"/* ]] && return 0; done
    return 1
}
unmount_all() {
    local rc=0 n=0 st mp src bases=("$@")
    (( ${#bases[@]} )) || bases=("$BASE" "$ISO_BASE")
    # anything mounted there at all? (no password needed if not)
    if ! findmnt -rn -o TARGET | while IFS= read -r mp; do
            under_bases "$(printf '%b' "$mp")" "${bases[@]}" && exit 0; done; then
        say "Nothing is mounted under ${bases[*]}."
        return 0
    fi
    ensure_sudo "sudo is needed to unmount."
    status "Unmounting..."
    # 1. Images vhdx-mount knows about (also stops any helper process it started)
    for st in "$STATE"/*.state; do
        [[ -e "$st" ]] || continue
        load_state "$st"
        under_bases "$MP" "${bases[@]}" || continue
        if [[ -n "$MP" ]] && mountpoint -q "$MP"; then
            n=$(( n + 1 ))
            unmount_state "$st" || rc=1
        else
            release >/dev/null 2>&1; rm -f -- "$st"     # stale record
        fi
    done
    # 2. Anything else still mounted there (mounted by hand, or records lost);
    #    deepest first. findmnt escapes spaces etc. as \xNN, printf %b decodes them.
    while IFS= read -r mp; do
        mp=$(printf '%b' "$mp")
        under_bases "$mp" "${bases[@]}" || continue
        n=$(( n + 1 ))
        src=$(findmnt -rno SOURCE --mountpoint "$mp" | head -n1)
        src=$(printf '%b' "$src")
        if try_umount "$mp"; then
            sudo rmdir "$mp" 2>/dev/null
            if [[ -n "$LAZY_DEV" ]]; then after_release detach_source "$src"; else detach_source "$src"; fi
            say "✓ Unmounted: $mp"
            inside "$mp" && mc_cd "$(dirname -- "$mp")"
        else
            say "✗ Still in use: $mp${BUSY_BY:+ (by $BUSY_BY)}"
            rc=1
        fi
    done < <(findmnt -rn -o TARGET | sort -r)
    (( n )) || say "Nothing is mounted under ${bases[*]}."
    return $rc
}

list_mounts() {
    local st found=0
    for st in "$STATE"/*.state; do
        [[ -e "$st" ]] || continue
        load_state "$st"
        if mountpoint -q "$MP"; then
            printf '%-40s %s (%s)\n' "$MP" "$FILE" "$MODE"; found=1
        fi
    done
    (( found )) || echo "No images mounted."
}

resolve_file() {
    local f="$1"
    # mc may pass backslash-escaped names; fall back to the unescaped form
    [[ -e "$f" ]] || f=$(printf '%s' "$f" | sed 's/\\//g')
    [[ -f "$f" ]] || die "File not found: $1"
    realpath -e -- "$f"
}

# Identity of a file (device:inode), so the same image is recognised under any path
file_id() { stat -L -c '%d:%i' -- "$1" 2>/dev/null || sudo -n stat -L -c '%d:%i' -- "$1" 2>/dev/null; }

new_state_path() {   # unique per image file
    local name; name=$(basename -- "$1"); name=${name%.*}
    printf '%s/%s.%s.state' "$STATE" "$name" "$(printf '%s' "$1" | md5sum | cut -c1-8)"
}

find_state() {   # image path -> state file recorded for it (any path to the same file)
    local want=$1 want_id st
    want_id=$(file_id "$want")
    for st in "$STATE"/*.state; do
        [[ -e "$st" ]] || continue
        ( load_state "$st"
          [[ "$FILE" == "$want" ]] || { [[ -n "$want_id" ]] && [[ "$(file_id "$FILE")" == "$want_id" ]]; }
        ) && { printf '%s' "$st"; return 0; }
    done
    return 1
}

# Is this image file already open by any qemu-nbd process (ours, older, or started by hand)?
# Prints a description of where it's in use; returns 1 if it isn't.
image_in_use() {
    local id pid ids dev nbd mp desc=""
    id=$(file_id "$1") || return 1
    for pid in $(pgrep -x qemu-nbd); do
        # read the process's open files (root's processes need sudo)
        if [[ "$(stat -c %u "/proc/$pid" 2>/dev/null)" == "$(id -u)" ]]; then
            ids=$(stat -L -c '%d:%i' /proc/"$pid"/fd/* 2>/dev/null)
        else
            ids=$(sudo sh -c "stat -L -c '%d:%i' /proc/$pid/fd/* 2>/dev/null")
        fi
        grep -qxF -- "$id" <<<"$ids" || continue
        desc="qemu-nbd (PID $pid)"
        for dev in /sys/block/nbd*; do
            [[ "$(cat "$dev/pid" 2>/dev/null)" == "$pid" ]] || continue
            nbd="/dev/${dev##*/}"
            desc+=", attached as $nbd"
            mp=$(lsblk -nrpo MOUNTPOINT "$nbd" 2>/dev/null | grep -m1 . | sed 's/\\x20/ /g')
            [[ -n "$mp" ]] && desc+=", mounted at $mp"
        done
        printf '%s' "$desc"
        return 0
    done
    return 1
}

mount_image() {
    local mode=$1 arg=$2 fmt name st part start i fstype mopts reply
    FILE=$(resolve_file "$arg") || exit 1
    local kind=disk mbase=$BASE
    case "${FILE,,}" in
        *.vhdx) fmt=vhdx ;;
        *.vhd)  fmt=vpc ;;
        *.iso)  fmt=raw; kind=iso; mbase=$ISO_BASE
                mode=ro ;;      # ISOs are always read-only
        *)      die "Not a .vhdx, .vhd or .iso file: $FILE" ;;
    esac
    name=$(basename -- "$FILE"); name=${name%.*}
    UI_TITLE=" Mount image "; UI_HEAD=("$(basename -- "$FILE")")

    # Already mounted by vhdx-mount? Offer to unmount (so Enter in mc toggles).
    if st=$(find_state "$FILE"); then
        local want="$FILE"
        load_state "$st"
        if [[ -n "$MP" ]] && mountpoint -q "$MP"; then
            UI_TITLE=" Unmount "
            say "Mounted at $MP ($([[ $MODE == ro ]] && echo read-only || echo read-write))."
            if [[ "$mode" != "$MODE" ]]; then
                say "To mount it $([[ $mode == ro ]] && echo read-only || echo read-write), unmount it first."
            fi
            if confirm "Unmount it?"; then
                MSGS=()
                ensure_sudo "sudo is needed to unmount."
                status "Unmounting..."
                unmount_state "$st"
            else
                exit 0
            fi
            pause; exit 0
        fi
        release >/dev/null 2>&1      # leftovers from an earlier session
        rm -f -- "$st"
        FILE="$want"
    fi

    need qemu-nbd qemu-img
    # Mount folder: /mnt/vhdx/<name>, or "<name> (2)" etc. if a different image uses that name
    MP="$mbase/$name"; i=2
    while mountpoint -q "$MP" 2>/dev/null || { [[ -d "$MP" ]] && [[ -n "$(ls -A -- "$MP" 2>/dev/null)" ]]; }; do
        MP="$mbase/$name ($i)"; i=$(( i + 1 ))
    done
    UI_HEAD+=("→ $MP  ($([[ $mode == ro ]] && echo read-only || echo read-write))")
    ensure_sudo "sudo is needed to attach and mount the image."
    cd / 2>/dev/null

    # Open somewhere else (mounted by hand, an older version, lost records)?
    # Never attach the same image twice: two writers would corrupt it.
    local inuse
    if inuse=$(image_in_use "$FILE"); then
        die "This image is already in use: $inuse.
       It won't be attached a second time. Unmount it first (F2 -> U, or: vhdx-mount -u --all)."
    fi

    st=$(new_state_path "$FILE")
    NBD=""; LOOP=""; SERVER_PID=""; SOCK=""; MODE=$mode
    local ro_flag=(); [[ "$mode" == ro ]] && ro_flag=(--read-only)
    local img_opts="driver=$fmt,file.driver=file,file.filename=$(optesc "$FILE"),file.locking=off"

    if ! sudo modprobe nbd max_part=16; then
        if [[ ! -d "/lib/modules/$(uname -r)" ]]; then
            die "The running kernel ($(uname -r)) was updated and its modules were removed.
       Reboot to start the new kernel, then try again."
        fi
        die "Could not load the nbd kernel module (is nbd enabled in your kernel?)."
    fi

    # Find a free /dev/nbdX
    for i in /sys/block/nbd*; do
        if [[ "$(cat "$i/size")" == "0" && ! -e "$i/pid" ]]; then NBD="/dev/${i##*/}"; break; fi
    done
    [[ -n "$NBD" ]] || die "No free /dev/nbd device."
    save_state "$st"     # so a failed attempt can be cleaned up later

    status "Attaching..."
    if sudo test -r "$FILE"; then
        sudo qemu-nbd --connect="$NBD" "${ro_flag[@]}" --image-opts "$img_opts" \
            || { release; rm -f -- "$st"; die "qemu-nbd could not open the image."; }
    else
        # root can't read it (NFS root_squash, gvfs/FUSE share): serve it as this user
        SOCK="$STATE/s.$$.sock"
        qemu-nbd "${ro_flag[@]}" --fork --persistent --socket="$SOCK" \
                 --pid-file="$STATE/s.$$.pid" --image-opts "$img_opts" \
            || { rm -f -- "$st"; die "qemu-nbd could not open the image as $USER."; }
        SERVER_PID=$(cat "$STATE/s.$$.pid" 2>/dev/null); rm -f -- "$STATE/s.$$.pid"
        save_state "$st"
        sudo qemu-nbd --connect="$NBD" "${ro_flag[@]}" \
                 --image-opts "driver=nbd,server.type=unix,server.path=$(optesc "$SOCK")" \
            || { release; rm -f -- "$st"; die "Could not attach the image served as $USER."; }
    fi
    save_state "$st"

    # Wait for the device and its partitions
    for i in {1..50}; do [[ "$(cat "/sys/block/${NBD##*/}/size")" != "0" ]] && break; sleep 0.1; done
    sudo udevadm settle 2>/dev/null
    if [[ "$kind" == iso ]]; then
        part=$NBD          # ISO 9660 / UDF sits on the whole image (also for hybrid ISOs)
    else
        part=""
        for i in {1..30}; do
            part=$(lsblk -nrpo NAME,FSTYPE "$NBD" 2>/dev/null | awk '$2 == "ntfs" { print $1; exit }')
            [[ -n "$part" ]] && break
            [[ -e "${NBD}p1" ]] && { part="${NBD}p1"; break; }
            sleep 0.1
        done
        if [[ -z "$part" ]]; then
            # nbd was loaded earlier without partition support: map partition 1 via a loop device
            start=$(sudo partx -g -o START -n 1 "$NBD" 2>/dev/null | tr -d ' ')
            if [[ -n "$start" ]]; then
                local lro=(); [[ "$mode" == ro ]] && lro=(-r)
                LOOP=$(sudo losetup -f --show "${lro[@]}" -o $(( start * 512 )) "$NBD") \
                    || { release; rm -f -- "$st"; die "Could not map the partition."; }
                part=$LOOP
                save_state "$st"
            else
                part=$NBD      # no partition table: filesystem on the whole disk
            fi
        fi
    fi

    status "Mounting..."
    sudo mkdir -p "$MP"
    mopts="$mode,uid=$(id -u),gid=$(id -g)"
    fstype=""
    if [[ "$kind" == iso ]]; then
        # UDF first (game DVDs: long file names), then ISO 9660
        for fstype in udf iso9660; do
            sudo mount -t "$fstype" -o "$mopts" "$part" "$MP" 2>/dev/null && break
            fstype=""
        done
        if [[ -z "$fstype" ]]; then
            release; rm -f -- "$st"
            die "Could not mount the ISO (not an ISO 9660 / UDF image?)."
        fi
    elif sudo mount -t ntfs3 -o "$mopts" "$part" "$MP" 2>/dev/null; then
        fstype=ntfs3
    elif command -v ntfs-3g >/dev/null && sudo ntfs-3g -o "$mopts" "$part" "$MP" 2>/dev/null; then
        fstype=ntfs-3g
    elif sudo mount -o "$mode" "$part" "$MP"; then
        fstype=$(findmnt -rno FSTYPE "$MP")
    else
        release; rm -f -- "$st"
        die "Could not mount the partition (not NTFS, or the volume needs a check in Windows)."
    fi
    save_state "$st"

    if (( UI )); then
        say "✓ Mounted ($fstype)"
    else
        echo
        echo "Mounted: $FILE"
        echo "     at: $MP   ($([[ $mode == ro ]] && echo read-only || echo read-write), $fstype)"
        echo "Press Enter on the image again, or F2 -> D, to unmount."
    fi
    mc_cd "$MP"          # started from the F2 menu: the panel opens the folder
    pause
}

# ---------- main ----------
MODE_ARG=ro
case "${1:-}" in
    -h|--help|"")
        sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -l|--list)
        list_mounts; exit 0 ;;
    -u|--unmount)
        [[ -n "${2:-}" ]] || die "Usage: vhdx-mount -u FILE | FOLDER | --all"
        UI_TITLE=" Unmount "; ui_start
        target="$2"
        [[ -e "$target" ]] || target=$(printf '%s' "$target" | sed 's/\\//g')
        # /mnt/vhdx itself means "everything"
        if [[ "$target" == "--all" ]]; then
            UI_HEAD=("Everything in $BASE and $ISO_BASE")
            unmount_all; rc=$?
            pause; exit $rc
        fi
        if [[ -d "$target" ]]; then
            d=$(realpath -e -- "$target")
            if [[ "$d" == "$BASE" || "$d" == "$ISO_BASE" ]]; then
                UI_HEAD=("Everything in $d")
                unmount_all "$d"; rc=$?
                pause; exit $rc
            fi
        fi
        if [[ -d "$target" ]]; then
            # A mounted image's folder (or anything inside one): find which image it is
            d=$(realpath -e -- "$target")
            found=""
            for st in "$STATE"/*.state; do
                [[ -e "$st" ]] || continue
                load_state "$st"
                [[ -n "$MP" ]] || continue
                if [[ "$d" == "$MP" || "$d" == "$MP"/* ]]; then found=$st; break; fi
            done
            [[ -n "$found" ]] || die "Not a mounted disk image: $d
       Put the cursor on the image file, or on its folder under $BASE or $ISO_BASE."
            UI_HEAD=("$MP")
            ensure_sudo "sudo is needed to unmount."
            status "Unmounting..."
            unmount_state "$found"; rc=$?
            pause; exit $rc
        fi
        f=$(resolve_file "$target") || exit 1
        st=$(find_state "$f") || die "Not mounted by vhdx-mount: $f
       (F2 -> U unmounts everything under $BASE and $ISO_BASE.)"
        UI_HEAD=("$(basename -- "$f")")
        ensure_sudo "sudo is needed to unmount."
        status "Unmounting..."
        unmount_state "$st"; rc=$?
        pause; exit $rc ;;
    --rw)
        MODE_ARG=rw; shift ;;
esac
[[ -n "${1:-}" ]] || die "No file given."
ui_start
mount_image "$MODE_ARG" "$1"
VHDX_MOUNT_END
chmod +x "$HOME/bin/vhdx-mount"

# ---------- mc-extract helper (F2 -> X) ----------
cat > "$HOME/bin/mc-extract" << 'MC_EXTRACT_END'
#!/bin/bash
# mc-extract ARCHIVE TARGET_FOLDER
# Extract a whole archive into TARGET_FOLDER in one go (used by mc's F2 -> X).
# Single compressed files (.gz, .xz, .zst, ...) are decompressed there.
# Much faster and more reliable than copying files out of mc's archive view,
# which runs a separate extraction for every file.
set -u

pause() {
    if [[ -t 0 ]]; then read -rsn1 -p "Press any key to return..." || true; echo; fi
}
die() { echo "ERROR: $*" >&2; pause; exit 1; }

[[ $# -eq 2 ]] || die "Usage: mc-extract ARCHIVE TARGET_FOLDER"
arc=$1; dest=$2
# mc may pass backslash-escaped names; fall back to the unescaped form
[[ -e "$arc" ]]  || arc=$(printf '%s' "$arc" | sed 's/\\//g')
[[ -d "$dest" ]] || dest=$(printf '%s' "$dest" | sed 's/\\//g')
[[ -f "$arc" ]]  || die "Not an archive file: $1"
[[ -d "$dest" ]] || die "Target folder not found: $2
       The other panel must show a normal folder (not an archive or network panel)."
[[ -w "$dest" ]] || die "No permission to write to $dest"

arc=$(realpath -e -- "$arc")
dest=$(realpath -e -- "$dest")
# Work from the target folder (also avoids "getcwd: cannot access parent directories")
cd -- "$dest" || die "Cannot enter $dest"

echo "Extracting: $(basename -- "$arc")"
echo "        to: $dest"
echo

# single compressed file: decompress "name.ext" to "name" with the matching tool
decompress_one() {   # tool...
    local base out
    base=$(basename -- "$arc"); out="$dest/${base%.*}"
    if [[ -e "$out" ]]; then
        read -rn1 -p "$(basename -- "$out") already exists. Overwrite? [y/N] " a; echo
        [[ "$a" == [yY] ]] || { echo "Skipped."; return 1; }
    fi
    command -v "$1" >/dev/null || { echo "ERROR: '$1' not found." >&2; return 1; }
    "$@" < "$arc" > "$out" && echo "Decompressed: $(basename -- "$out")"
}

case "${arc,,}" in
    *.tar|*.tar.gz|*.tgz|*.tar.bz2|*.tbz2|*.tar.xz|*.txz|*.tar.zst|*.tzst|*.tar.lz4|*.tar.lz|*.tlz|*.tar.lzma|*.tar.lzo|*.tar.z|*.taz)
        # tar picks the decompressor itself; a dot per ~20 MB so you can see it's working
        tar -xaf "$arc" -C "$dest" --checkpoint=2000 --checkpoint-action=dot
        rc=$?; echo ;;
    *.gz|*.z)   decompress_one gzip -dc;   rc=$? ;;
    *.bz2)      decompress_one bzip2 -dc;  rc=$? ;;
    *.xz)       decompress_one xz -dc;     rc=$? ;;
    *.lzma)     decompress_one xz --format=lzma -dc; rc=$? ;;
    *.zst)      decompress_one zstd -dcq;  rc=$? ;;
    *.lz4)      decompress_one lz4 -dc;    rc=$? ;;
    *.lz)       decompress_one lzip -dc;   rc=$? ;;
    *.lzo)      decompress_one lzop -dc;   rc=$? ;;
    *)
        command -v 7z >/dev/null || die "7z not found. Install it: sudo pacman -S 7zip"
        # -bsp1: progress percentage. 7z asks before overwriting existing files.
        7z x -bsp1 -o"$dest" -- "$arc"
        rc=$? ;;
esac

echo
if [[ $rc -eq 0 ]]; then
    echo "Done."
else
    echo "Extraction finished with errors (exit code $rc)."
    echo "For multi-part archives, run it on the first part (.part1.rar, .rar or .001)."
fi
pause
exit $rc
MC_EXTRACT_END
chmod +x "$HOME/bin/mc-extract"

# ---------- mc-drop helper (F2 -> I: drop files from other apps into mc's folder) ----------
cat > "$HOME/bin/mc-drop" << 'MC_DROP_END'
#!/bin/bash
# mc-drop TARGET_FOLDER
# Receive files dragged in from other apps (file manager, browser, desktop) and copy
# them into TARGET_FOLDER (used by mc's F2 -> I, with mc's current folder).
# Opens a small dragon-drop window to drop onto. Local files are copied (cp asks before
# overwriting); http(s) links, e.g. images dragged from a browser, are downloaded.
set -u

pause() {
    if [[ -t 0 ]]; then read -rsn1 -p "Press any key to return..." || true; echo; fi
}
die() { echo "ERROR: $*" >&2; pause; exit 1; }

dest=${1:-}
[[ -d "$dest" ]] || dest=$(printf '%s' "$dest" | sed 's/\\//g')     # mc-escaped names
[[ -d "$dest" ]] || die "Folder not found: ${1:-}
       mc's panel must show a normal folder (not an archive or network panel)."
[[ -w "$dest" ]] || die "No permission to write to $dest"
dest=$(realpath -e -- "$dest")
command -v dragon-drop >/dev/null || die "dragon-drop not found. Install it from the AUR, e.g.: yay -S dragon-drop"
[[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] || die "Needs a graphical session."

# file:///home/x/My%20File.txt -> /home/x/My File.txt ; https://a/b/c%20d.png -> c d.png
url_path() { python3 -c 'import sys, urllib.parse as u; print(u.unquote(u.urlparse(sys.argv[1]).path))' "$1"; }

# Don't overwrite downloads: "name.png" -> "name (1).png" if it exists
free_name() {
    local base=$1 stem ext i=1 cand=$1
    [[ "$base" == *.* ]] && { stem=${base%.*}; ext=".${base##*.}"; } || { stem=$base; ext=""; }
    while [[ -e "$dest/$cand" ]]; do cand="$stem ($i)$ext"; i=$(( i + 1 )); done
    printf '%s' "$cand"
}

echo "Drop files onto the small dragon-drop window to copy them into:"
echo "  $dest"
echo "(Close that window to cancel.)"
mapfile -t uris < <(dragon-drop --target --and-exit 2>/dev/null)
if (( ${#uris[@]} == 0 )); then
    echo "Nothing dropped."
    pause; exit 0
fi

copied=0; failed=0
for u in "${uris[@]}"; do
    u=${u%$'\r'}
    [[ -n "$u" ]] || continue
    case "$u" in
        file://*)
            src=$(url_path "$u")
            if [[ ! -e "$src" ]]; then
                echo "Not found: $src"; failed=$(( failed + 1 )); continue
            fi
            if [[ "$(dirname -- "$(realpath -e -- "$src")")" == "$dest" ]]; then
                echo "Already here: $(basename -- "$src")"; continue
            fi
            # -i: ask before overwriting an existing file; -r: folders too; -p: keep times
            if cp -rip -- "$src" "$dest/"; then
                echo "Copied:     $(basename -- "$src")"; copied=$(( copied + 1 ))
            else
                failed=$(( failed + 1 ))
            fi ;;
        http://*|https://*)
            name=$(basename -- "$(url_path "$u")")
            [[ -n "$name" && "$name" != "/" ]] || name="download"
            name=$(free_name "$name")
            echo "Downloading: $name"
            if curl -fL --progress-bar -o "$dest/$name" -- "$u"; then
                copied=$(( copied + 1 ))
            else
                rm -f -- "$dest/$name"; echo "Download failed: $u"; failed=$(( failed + 1 ))
            fi ;;
        *)
            echo "Skipped (not a file or link): $u"; failed=$(( failed + 1 )) ;;
    esac
done

echo
echo "Done: $copied item(s) added to $dest$( (( failed )) && echo ", $failed failed")."
pause
MC_DROP_END
chmod +x "$HOME/bin/mc-drop"

# ---------- mc-zip helper (F2 -> Z: zip selection into the other panel's folder) ----------
cat > "$HOME/bin/mc-zip" << 'MC_ZIP_END'
#!/bin/bash
# mc-zip - zip the selected files/folders into the other mc panel's folder.
#   mc-zip TARGET_DIR ITEM...   (run from the folder the items are in)
# One item: <item>.zip, several: <current folder>.zip. The name can be edited
# before it starts; an existing zip is never overwritten without asking.
set -u
pause() { [[ -t 0 ]] && { read -rsn1 -p "Press any key to return..." || true; echo; }; }
die()   { echo "ERROR: $*" >&2; pause; exit 1; }

target=${1:-}; shift || true
# mc may pass backslash-escaped names; fall back to the unescaped form
unesc() { [[ -e "$1" ]] && printf '%s' "$1" || printf '%s' "$1" | sed 's/\\\(.\)/\1/g'; }
[[ -n "$target" ]] || die "Usage: mc-zip TARGET_DIR ITEM..."
target=$(unesc "$target")
[[ -d "$target" ]] || die "The other panel isn't a normal folder: $target
       (Inside an archive or on a remote connection? Open a local folder there.)"
[[ -w "$target" ]] || die "No permission to write to: $target"

items=()
for a in "$@"; do
    a=$(unesc "$a"); a=${a%/}
    [[ "$a" == ".." || "$a" == "." || -z "$a" ]] && continue
    [[ -e "$a" ]] || die "Not found: $a"
    items+=("$a")
done
(( ${#items[@]} )) || die "Nothing selected. Put the cursor on a file or folder, or select several with Insert."

if (( ${#items[@]} == 1 )); then
    base=$(basename -- "${items[0]}")
    [[ -f "${items[0]}" && "$base" == ?*.* ]] && base=${base%.*}   # game.iso -> game.zip
else
    base=$(basename -- "$PWD")
fi
name="$base.zip"

if (( ${#items[@]} == 1 )); then what="${items[0]}"; else what="${#items[@]} items"; fi
echo "Zip:  $what"
echo "Into: $target"
if [[ -t 0 ]]; then
    read -e -r -i "$name" -p "Name: " name || exit 0
    [[ -n "$name" ]] || exit 0
    [[ "$name" == *.zip ]] || name+=".zip"
fi
out="$target/$name"
if [[ -e "$out" ]]; then
    reply=n
    [[ -t 0 ]] && read -rn1 -p "$name already exists. Overwrite? [y/N] " reply && echo
    [[ "$reply" == [yY] ]] || { echo "Cancelled."; pause; exit 0; }
    rm -f -- "$out"
fi
# don't pack the new zip into itself (both panels on the same folder)
case "$(realpath -m -- "$out")" in
    "$(realpath -m -- "$PWD")"/*) for i in "${!items[@]}"; do
        [[ "$(realpath -m -- "${items[$i]}")" == "$(realpath -m -- "$out")" ]] && unset 'items[i]'; done ;;
esac

echo
if command -v 7z >/dev/null; then
    7z a -tzip -mx=5 -bsp1 -bso0 -- "$out" "${items[@]}"; rc=$?
elif command -v zip >/dev/null; then
    zip -r -y "$out" "${items[@]}"; rc=$?
else
    die "Neither 7z nor zip is installed: sudo pacman -S 7zip zip"
fi
echo
if (( rc == 0 )); then
    echo "Done: $out ($(du -h -- "$out" | cut -f1))"
else
    echo "zip failed (code $rc)."; rm -f -- "$out"
fi
pause
exit $rc
MC_ZIP_END
chmod +x "$HOME/bin/mc-zip"

# ---------- vhdx_from_folder.sh (pack a folder into a VHDX) ----------
echo "[3/8] Installing vhdx_from_folder.sh"
cat > "$HOME/bin/vhdx_from_folder.sh" << 'VHDX_FROM_FOLDER_END'
#!/bin/bash
#
# vhdx_from_folder.sh - Linux/Unraid port of VhdxFromFolder_v.2.ps1
#
# Creates an NTFS-formatted VHDX sized to fit a source folder and copies the
# folder into it. The result mounts in Windows by double-clicking it.
#
# How it works:
#   1. Measures the folder's "size on disk" (each file rounded up to 4 KB NTFS
#      clusters), adds NTFS metadata overhead plus a safety margin, rounds to MB.
#   2. Builds the disk with an MBR partition table and one primary NTFS partition
#      (same layout diskpart's "create partition primary" makes).
#   3. Copies the folder with rsync.
#   4. Leaves a finished, detached .vhdx.
#
# Two methods to build the disk:
#   nbd      Creates the .vhdx directly and writes into it through qemu-nbd.
#            No temporary space needed. Needs the "nbd" kernel module.
#   convert  Builds a sparse raw image, then converts it to .vhdx with qemu-img.
#            Needs temporary free space about equal to the data size.
#   auto     (default) uses convert; stops with a message if there is no room for
#            the temporary image. nbd is only used when asked for explicitly.
#
# Requirements (all present on a stock Unraid 6.x/7.x unless noted):
#   root, bash, find, awk, sfdisk, losetup, qemu-img (and qemu-nbd for nbd),
#   mkntfs + ntfs-3g (from the ntfs-3g package), rsync.
#   Arch Linux: sudo pacman -S qemu-img ntfs-3g rsync   (run the script with sudo)
#   When run with sudo, the finished VHDX and its log are owned by you, not root.
#
# Unraid notes:
#   * Scripts on the flash drive (/boot) can't be executed directly. Run with:
#         bash /boot/scripts/vhdx_from_folder.sh "/mnt/user/Games/Some Folder"
#     or copy the script to /tmp or a share and chmod +x it.
#   * For speed, put the output (and --temp-dir) on a disk or pool path such as
#     /mnt/cache/... or /mnt/disk1/... rather than /mnt/user/... (FUSE layer).
#   * Works fine from the User Scripts plugin; use "Run in background" for big folders.
#
# Examples:
#   ./vhdx_from_folder.sh "/mnt/user/Games/Graveyard Keeper 2" -o "/mnt/cache/vhdx/Graveyard.Keeper.2.vhdx"
#   ./vhdx_from_folder.sh "/mnt/user/Games/Graveyard Keeper 2" --contents-only
#   ./vhdx_from_folder.sh "/mnt/user/Games/Graveyard Keeper 2" --background   # survives closing SSH

set -Eeuo pipefail

SCRIPT_NAME=$(basename "$0")
SCRIPT_PATH=$(realpath -- "$0")
ORIG_ARGS=("$@")

usage() {
    cat <<EOF
Usage: $SCRIPT_NAME [options] SOURCE_FOLDER

Options:
  -o, --output PATH       VHDX to create. Default: <parent of source>/<FolderName>.vhdx
  -l, --label LABEL       NTFS volume label (max 32 chars). Default: folder name
      --fixed             Create a preallocated (fixed) VHDX instead of dynamic
      --extra-percent N   Safety margin in percent (0-100). Default: 3
      --extra-mb N        Extra headroom in MB for NTFS metadata/journal. Default: 128
      --contents-only     Copy the folder's contents to the VHDX root instead of the folder itself
  -b, --background        Detach and keep running after you close SSH. Output goes to
                          <output name>.log next to the VHDX
  -f, --foreground        Run attached to the terminal (don't ask about background)
                          Without -b or -f you are asked at startup; no answer in
                          10 seconds = background.
      --method M          auto | nbd | convert. Default: auto
      --temp-dir DIR      Where the temporary raw image goes (convert method).
                          Default: same folder as the output
      --ntfs-driver D     auto | ntfs-3g | ntfs3 (kernel driver, usually faster).
                          Default: auto (ntfs-3g if installed)
  -h, --help              Show this help
EOF
}

die()  { printf '\e[31mERROR: %s\e[0m\n' "$*" >&2; exit 1; }
info() { printf '\e[36m%s\e[0m\n' "$*"; }
ok()   { printf '\e[32m%s\e[0m\n' "$*"; }
warn() { printf '\e[33m%s\e[0m\n' "$*" >&2; }

# ---------- Parse arguments ----------
SOURCE=""
OUTPUT=""
LABEL=""
FIXED=0
EXTRA_PERCENT=3
EXTRA_MB=128
CONTENTS_ONLY=0
METHOD="auto"
TEMP_DIR=""
NTFS_DRIVER="auto"
BACKGROUND=0
FOREGROUND=0

# When started with sudo, hand created files back to the user who ran sudo
give_to_user() {
    if [[ -n "${SUDO_UID:-}" && "${SUDO_UID}" != "0" ]]; then
        chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" -- "$@" 2>/dev/null || true
    fi
}

need_arg() { [[ $# -ge 2 && -n "$2" ]] || die "Option $1 needs a value."; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|--output)      need_arg "$@"; OUTPUT="$2"; shift 2 ;;
        -l|--label)       need_arg "$@"; LABEL="$2"; shift 2 ;;
        --fixed)          FIXED=1; shift ;;
        --extra-percent)  need_arg "$@"; EXTRA_PERCENT="$2"; shift 2 ;;
        --extra-mb)       need_arg "$@"; EXTRA_MB="$2"; shift 2 ;;
        --contents-only)  CONTENTS_ONLY=1; shift ;;
        -b|--background)  BACKGROUND=1; shift ;;
        -f|--foreground)  FOREGROUND=1; shift ;;
        --method)         need_arg "$@"; METHOD="$2"; shift 2 ;;
        --temp-dir)       need_arg "$@"; TEMP_DIR="$2"; shift 2 ;;
        --ntfs-driver)    need_arg "$@"; NTFS_DRIVER="$2"; shift 2 ;;
        -h|--help)        usage; exit 0 ;;
        --)               shift; [[ $# -gt 0 ]] && { SOURCE="$1"; shift; } ;;
        -*)               usage >&2; die "Unknown option: $1" ;;
        *)                [[ -z "$SOURCE" ]] || die "Only one source folder allowed (got '$SOURCE' and '$1')."
                          SOURCE="$1"; shift ;;
    esac
done

[[ -n "$SOURCE" ]] || { usage >&2; exit 1; }
[[ "$EXTRA_PERCENT" =~ ^[0-9]+$ ]] && (( EXTRA_PERCENT <= 100 )) || die "--extra-percent must be 0-100."
[[ "$EXTRA_MB" =~ ^[0-9]+$ ]] && (( EXTRA_MB <= 100000 )) || die "--extra-mb must be 0-100000."
[[ "$METHOD" =~ ^(auto|nbd|convert)$ ]] || die "--method must be auto, nbd or convert."
[[ "$NTFS_DRIVER" =~ ^(auto|ntfs-3g|ntfs3)$ ]] || die "--ntfs-driver must be auto, ntfs-3g or ntfs3."

# ---------- Root check ----------
if [[ $EUID -ne 0 ]]; then
    die "This script must run as root (it creates loop/nbd devices and mounts filesystems).
       On Unraid you are normally root already. Elsewhere use: sudo $SCRIPT_NAME ..."
fi

# ---------- Tool checks ----------
for cmd in find awk sfdisk losetup mkntfs mount umount qemu-img; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done
have_ntfs3()  { grep -qw ntfs3 /proc/filesystems 2>/dev/null || modprobe ntfs3 2>/dev/null; }
have_ntfs3g() { command -v ntfs-3g >/dev/null 2>&1; }
case "$NTFS_DRIVER" in
    ntfs-3g) have_ntfs3g || die "ntfs-3g not found."; NTFS_MOUNT="ntfs-3g" ;;
    ntfs3)   have_ntfs3  || die "The ntfs3 kernel driver is not available."; NTFS_MOUNT="ntfs3" ;;
    *)       if have_ntfs3g; then NTFS_MOUNT="ntfs-3g"
             elif have_ntfs3; then NTFS_MOUNT="ntfs3"
             else die "No way to mount NTFS read-write (neither ntfs-3g nor the ntfs3 kernel driver found)."; fi ;;
esac
HAVE_RSYNC=0
command -v rsync >/dev/null 2>&1 && HAVE_RSYNC=1

# ---------- Validate input ----------
[[ -d "$SOURCE" ]] || die "Source folder not found: $SOURCE"
SRC=$(realpath -e -- "$SOURCE")
[[ "$SRC" != "/" ]] || die "Refusing to package the root filesystem."
FOLDER_NAME=$(basename -- "$SRC")

if [[ -z "$OUTPUT" ]]; then
    OUTPUT="$(dirname -- "$SRC")/$FOLDER_NAME.vhdx"
fi
OUTPUT=$(realpath -m -- "$OUTPUT")
[[ "${OUTPUT,,}" == *.vhdx ]] || OUTPUT="$OUTPUT.vhdx"

[[ ! -e "$OUTPUT" ]] || die "VHDX already exists: $OUTPUT"
case "$OUTPUT/" in
    "$SRC"/*) die "VHDX path must not be inside the source folder." ;;
esac
OUT_DIR=$(dirname -- "$OUTPUT")
mkdir -p -- "$OUT_DIR"

[[ -n "$LABEL" ]] || LABEL="$FOLDER_NAME"
LABEL=${LABEL//\"/}
LABEL=${LABEL:0:32}

# ---------- Background mode: detach from the terminal ----------
# Relaunch this script in its own session with hang-up (SIGHUP) ignored, so closing
# SSH doesn't stop it. All checks above already ran here, so errors show up immediately.
# Ask (default: background after 10 s) unless -b/-f was given or there's no terminal.
if [[ $BACKGROUND -eq 0 && $FOREGROUND -eq 0 && -z "${VHDX_BG_CHILD:-}" && -t 0 && -t 1 ]]; then
    ans=""
    for (( i = 10; i > 0; i-- )); do
        printf '\r\e[KRun in the background, so it keeps going if SSH disconnects? [Y/n] (Yes in %2ds) ' "$i"
        if read -r -s -n 1 -t 1 ans; then break; fi
    done
    echo
    case "$ans" in
        n|N) info "Running in the foreground." ;;
        *)   BACKGROUND=1 ;;
    esac
fi

if [[ $BACKGROUND -eq 1 && -z "${VHDX_BG_CHILD:-}" ]]; then
    command -v setsid >/dev/null 2>&1 || die "setsid not found; can't run in background."
    LOG="${OUTPUT%.*}.log"
    : > "$LOG" || die "Can't write log file: $LOG"
    give_to_user "$LOG"
    VHDX_BG_CHILD=1 setsid nohup bash "$SCRIPT_PATH" "${ORIG_ARGS[@]}" </dev/null >>"$LOG" 2>&1 &
    BG_PID=$!
    sleep 2
    if ! kill -0 "$BG_PID" 2>/dev/null; then
        cat "$LOG" >&2
        die "Background run exited straight away (see above)."
    fi
    ok "Running in the background (PID $BG_PID). You can close SSH now."
    echo
    echo "  Watch progress:  tail -f \"$LOG\"      (Ctrl+C only stops watching)"
    echo "  Still running?   ps -p $BG_PID"
    echo "  Cancel:          kill -TERM -- -$BG_PID      (deletes the unfinished VHDX)"
    echo
    exit 0
fi
if [[ -n "${VHDX_BG_CHILD:-}" ]]; then
    echo "=== $(date '+%F %T')  PID $$  background run: $SCRIPT_NAME ${ORIG_ARGS[*]}"
    echo "=== Cancel with: kill -TERM -- -$$"
fi

# ---------- Measure "size on disk" ----------
# The new volume uses 4 KB clusters, so round each file up to that.
# Symlinks are not counted and not copied (like robocopy /XJ skipping junctions).
CLUSTER=4096
info "Scanning '$SRC' ..."

read -r FILE_COUNT DIR_COUNT RAW_SIZE SIZE_ON_DISK SIZE_MB < <(
    find "$SRC" -mindepth 1 \( -type f -printf 'f %s\n' \) -o \( -type d -printf 'd 0\n' \) 2>/dev/null |
    awk -v c="$CLUSTER" -v pct="$EXTRA_PERCENT" -v xmb="$EXTRA_MB" '
        $1 == "f" { f++; r += $2; o += int(($2 + c - 1) / c) * c; next }
        $1 == "d" { d++ }
        END {
            # NTFS metadata: ~2 KB per file/folder entry (MFT record + index)
            req = (o + (f + d) * 2048) * (1 + pct / 100.0)
            mb  = req / 1048576
            mb  = (mb == int(mb)) ? mb : int(mb) + 1
            mb += xmb
            if (mb < 64) mb = 64          # sane minimum for NTFS
            printf "%.0f %.0f %.0f %.0f %.0f\n", f, d, r, o, mb
        }'
)

printf '  Files: %s   Folders: %s\n' "$FILE_COUNT" "$DIR_COUNT"
printf '  Size:         %s bytes\n' "$RAW_SIZE"
printf '  Size on disk: %s bytes\n' "$SIZE_ON_DISK"
ok "  VHDX maximum: $SIZE_MB MB ($([[ $FIXED -eq 1 ]] && echo fixed || echo dynamic))"

SUBFORMAT=$([[ $FIXED -eq 1 ]] && echo fixed || echo dynamic)
PART_START_SECTOR=2048                       # 1 MiB alignment, same as diskpart
PART_OFFSET=$(( PART_START_SECTOR * 512 ))
PART_BYTES=$(( SIZE_MB * 1024 * 1024 - PART_OFFSET ))

# ---------- Pick method ----------
nbd_available() {
    command -v qemu-nbd >/dev/null 2>&1 || return 1
    [[ -e /sys/module/nbd ]] || modprobe nbd max_part=0 2>/dev/null || return 1
    [[ -e /dev/nbd0 ]]
}

free_bytes() { df -PB1 -- "$1" 2>/dev/null | awk 'NR==2 {print $4}'; }

if [[ "$METHOD" == "auto" ]]; then
    # convert is much faster (plain loop file); nbd goes through qemu's slow VHDX
    # driver, so only use it when there isn't room for the temporary raw image.
    _tmp="${TEMP_DIR:-$OUT_DIR}"; mkdir -p -- "$_tmp"
    _need=$(( SIZE_ON_DISK + 256 * 1024 * 1024 ))
    if [[ "$(df -P -- "$_tmp" | awk 'NR==2{print $1}')" == "$(df -P -- "$OUT_DIR" | awk 'NR==2{print $1}')" ]]; then
        _need=$(( SIZE_ON_DISK * 2 + 512 * 1024 * 1024 ))
    fi
    _free=$(free_bytes "$_tmp"); _free=${_free:-0}
    if (( _free >= _need )); then
        METHOD="convert"
    else
        die "Not enough free space for the temporary raw image: need ~$(( _need / 1073741824 + 1 )) GB in $_tmp, have $(( _free / 1073741824 )) GB.
       Free up space, use --temp-dir on another drive, or (not recommended) --method nbd."
    fi
elif [[ "$METHOD" == "nbd" ]]; then
    nbd_available || die "nbd method requested but qemu-nbd or the nbd kernel module is unavailable."
    warn "WARNING: the nbd method is very slow, and if it is interrupted the kernel nbd device can"
    warn "         hang until the next reboot. Use --method convert whenever you have the space."
fi
info "Method: $METHOD"

# ---------- Live status helpers ----------
MNT=""; LOOPDEV=""; NBDDEV=""; NTFS_PID=""; RAW_TMP=""; STAT_DEV=""; CONVERT_PID=""; CONVERT_LOG=""
CREATED_OUTPUT=0; SUCCESS=0; CLEANING=0

fmt_time() {
    local s=$1
    printf '%02d:%02d:%02d' $(( s / 3600 )) $(( s % 3600 / 60 )) $(( s % 60 ))
}
dirty_bytes() {   # data still waiting in RAM to be written (system-wide, approximate)
    awk '/^(Dirty|Writeback):/ { s += $2 } END { printf "%.0f\n", s * 1024 }' /proc/meminfo
}
written_bytes() { # bytes written so far to the device we're flushing to
    if [[ -n "$STAT_DEV" && -r "/sys/block/$STAT_DEV/stat" ]]; then
        awk '{ printf "%.0f\n", $7 * 512 }' "/sys/block/$STAT_DEV/stat"
    else
        echo 0
    fi
}

# wait_status PID LABEL [TIMEOUT_SECONDS]
# Shows a live line (data left, speed, ETA, elapsed) until PID exits.
# Returns 0 when PID has exited, 1 if TIMEOUT was reached first.
wait_status() {
    local pid=$1 label=$2 timeout=${3:-0} start=$SECONDS
    local prev cur inst rate=0 left eta
    prev=$(written_bytes)
    while kill -0 "$pid" 2>/dev/null; do
        if (( timeout > 0 && SECONDS - start >= timeout )); then
            printf '\r\e[K'; return 1
        fi
        sleep 1 || true
        cur=$(written_bytes); inst=$(( cur - prev )); prev=$cur
        if (( inst < 0 )); then inst=0; fi
        if (( rate == 0 )); then rate=$inst; else rate=$(( (rate * 7 + inst * 3) / 10 )); fi
        left=$(dirty_bytes)
        if (( rate > 0 )); then eta=$(fmt_time $(( left / rate ))); else eta="--:--:--"; fi
        printf '\r\e[K  %s: ~%s MB left, %s MB/s, ETA %s, elapsed %s' "$label" \
            $(( left / 1048576 )) "$(awk -v r="$rate" 'BEGIN { printf "%.1f", r / 1048576 }')" \
            "$eta" "$(fmt_time $(( SECONDS - start )))"
    done
    printf '\r\e[K'
    return 0
}

# run_bg TIMEOUT LABEL CMD...  - run a step in the background with a live status line
run_bg() {
    local timeout=$1 label=$2; shift 2
    "$@" >/dev/null 2>&1 &
    local pid=$!
    if wait_status "$pid" "$label" "$timeout"; then
        wait "$pid" 2>/dev/null; return $?
    fi
    warn "  $label is still running after ${timeout}s - continuing without it."
    return 1
}

# convert_with_status RAW OUT - qemu-img convert with %, GB done, MB/s and ETA
convert_with_status() {
    local raw=$1 out=$2 total start=$SECONDS
    local pct="0.00" prev_rd=0 rd=0 inst rate=0 pct_rate=0 prev_pct=0 eta left rc
    # Only allocated data is actually read (holes are skipped), so that's the real workload
    total=$(( $(stat -c %b -- "$raw") * 512 ))
    (( total > 0 )) || total=1
    CONVERT_LOG=$(mktemp /tmp/vhdx_convert.XXXXXX)
    qemu-img convert -p -f raw -O vhdx -o subformat="$SUBFORMAT" -- "$raw" "$out" >"$CONVERT_LOG" 2>&1 &
    CONVERT_PID=$!
    while kill -0 "$CONVERT_PID" 2>/dev/null; do
        sleep 1 || true
        # qemu-img prints "    (28.06/100%)" separated by carriage returns; take the latest
        pct=$(tr '\r' '\n' < "$CONVERT_LOG" | grep -o '[0-9.]*/100%' | tail -n1 | cut -d/ -f1 || true)
        pct=${pct:-0.00}
        # bytes read so far by qemu-img (all its threads)
        rd=$(awk '/^rchar:/ { print $2 }' "/proc/$CONVERT_PID/io" 2>/dev/null || echo "$prev_rd")
        rd=${rd:-$prev_rd}
        inst=$(( rd - prev_rd )); prev_rd=$rd
        if (( inst < 0 )); then inst=0; fi
        if (( rate == 0 )); then rate=$inst; else rate=$(( (rate * 7 + inst * 3) / 10 )); fi
        if (( rd > 0 && rate > 0 )); then
            left=$(( total - rd )); if (( left < 0 )); then left=0; fi
            eta=$(fmt_time $(( left / rate )))
        else
            # fall back to qemu-img's own percentage rate
            eta=$(awk -v p="$pct" -v q="$prev_pct" -v r="$pct_rate" 'BEGIN {
                    d = p - q; if (d < 0) d = 0; r = (r == 0) ? d : (r * 0.7 + d * 0.3);
                    if (r > 0) { s = int((100 - p) / r); printf "%02d:%02d:%02d", s/3600, s%3600/60, s%60 }
                    else printf "--:--:--" }')
            pct_rate=$(awk -v p="$pct" -v q="$prev_pct" -v r="$pct_rate" 'BEGIN {
                    d = p - q; if (d < 0) d = 0; printf "%.4f", (r == 0) ? d : (r * 0.7 + d * 0.3) }')
        fi
        prev_pct=$pct
        printf '\r\e[K  Converting: %6s%%  %s / %s GB  %s MB/s  ETA %s  elapsed %s' "$pct" \
            "$(awk -v b="$rd" 'BEGIN { printf "%.1f", b / 1073741824 }')" \
            "$(awk -v b="$total" 'BEGIN { printf "%.1f", b / 1073741824 }')" \
            "$(awk -v r="$rate" 'BEGIN { printf "%.1f", r / 1048576 }')" \
            "$eta" "$(fmt_time $(( SECONDS - start )))"
    done
    printf '\r\e[K'
    rc=0; wait "$CONVERT_PID" || rc=$?
    CONVERT_PID=""
    if (( rc != 0 )); then
        tr '\r' '\n' < "$CONVERT_LOG" | grep -v '/100%' >&2
        rm -f -- "$CONVERT_LOG"; CONVERT_LOG=""
        die "qemu-img convert failed (exit code $rc)."
    fi
    rm -f -- "$CONVERT_LOG"; CONVERT_LOG=""
    ok "Converted in $(fmt_time $(( SECONDS - start )))."
}

# ---------- Fast abort: throw everything away without flushing ----------
# Nothing is written out, because the VHDX is deleted anyway.
abort_cleanup() {
    local p
    warn ""
    warn "Aborting - discarding the unfinished VHDX (unwritten data is dropped, not flushed)."
    warn "Cleanup is running - do NOT press Ctrl+C again, it only takes a few seconds."

    # 0. Stop a running qemu-img convert (background jobs don't get Ctrl+C on their own)
    [[ -n "$CONVERT_PID" ]] && kill -9 "$CONVERT_PID" 2>/dev/null && wait "$CONVERT_PID" 2>/dev/null
    [[ -n "$CONVERT_LOG" ]] && rm -f -- "$CONVERT_LOG"
    # 1. nbd: kill the qemu-nbd server first, so pending writes fail instantly instead of
    #    trickling through qemu's slow VHDX driver.
    if [[ -n "$NBDDEV" ]]; then
        p=$(cat "/sys/block/${NBDDEV##*/}/pid" 2>/dev/null)
        [[ -n "$p" ]] && kill -9 "$p" 2>/dev/null
        pkill -9 -f -- "qemu-nbd --connect=$NBDDEV " 2>/dev/null
    fi
    # 2. Kill the ntfs-3g driver (drops its buffers) and detach the mount
    [[ -n "$NTFS_PID" ]] && kill -9 "$NTFS_PID" 2>/dev/null
    if [[ -n "$MNT" ]]; then
        run_bg 30 "Unmounting" umount -l "$MNT"
        rmdir "$MNT" 2>/dev/null
    fi
    # 3. Delete the files now: unwritten data of a deleted file is simply discarded
    [[ -n "$RAW_TMP" ]] && rm -f -- "$RAW_TMP"
    if [[ $CREATED_OUTPUT -eq 1 ]]; then
        rm -f -- "$OUTPUT" && warn "Deleted incomplete $OUTPUT"
    fi
    # 4. Release the loop and nbd devices
    [[ -n "$LOOPDEV" ]] && run_bg 30 "Releasing $LOOPDEV" losetup -d "$LOOPDEV"
    [[ -n "$NBDDEV" ]]  && run_bg 30 "Releasing $NBDDEV" qemu-nbd -d "$NBDDEV"

    # Report anything that couldn't be released
    local left=()
    [[ -n "$MNT" ]] && mountpoint -q "$MNT" 2>/dev/null && left+=("mount $MNT")
    [[ -n "$LOOPDEV" ]] && losetup "$LOOPDEV" >/dev/null 2>&1 && left+=("loop device $LOOPDEV")
    if [[ -n "$NBDDEV" && "$(cat "/sys/block/${NBDDEV##*/}/size" 2>/dev/null)" != "0" ]]; then
        left+=("nbd device $NBDDEV")
    fi
    if (( ${#left[@]} )); then
        warn "Still busy (the kernel releases these on its own): ${left[*]}"
    else
        ok "Cleanup complete."
    fi
}

cleanup() {
    local rc=$?
    set +e
    trap 'printf "\n"; warn "Cleanup is running - please wait, do NOT press Ctrl+C again."' INT TERM HUP
    CLEANING=1
    if [[ $SUCCESS -ne 1 ]]; then
        abort_cleanup
        [[ $rc -eq 0 ]] && rc=1
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# ---------- Free-space check ----------
need_bytes=$(( SIZE_ON_DISK + 256 * 1024 * 1024 ))
[[ $FIXED -eq 1 ]] && need_bytes=$(( SIZE_MB * 1024 * 1024 ))
check_space() {   # dir bytes what
    local avail
    avail=$(df -PB1 -- "$1" | awk 'NR==2 {print $4}')
    if [[ -n "$avail" ]] && (( avail < $2 )); then
        die "Not enough free space in $1 for $3: need ~$(( $2 / 1048576 )) MB, have $(( avail / 1048576 )) MB."
    fi
}

# ---------- Create disk and get a block device for it ----------
if [[ "$METHOD" == "nbd" ]]; then
    check_space "$OUT_DIR" "$need_bytes" "the VHDX"

    info "Creating VHDX: $OUTPUT"
    qemu-img create -q -f vhdx -o subformat="$SUBFORMAT" "$OUTPUT" "${SIZE_MB}M"
    CREATED_OUTPUT=1

    for dev in /sys/block/nbd*; do
        n=${dev##*/}
        if [[ "$(cat "$dev/size")" == "0" && ! -e "$dev/pid" ]]; then
            if qemu-nbd --connect="/dev/$n" -f vhdx --cache=writeback "$OUTPUT" 2>/dev/null; then
                NBDDEV="/dev/$n"; break
            fi
        fi
    done
    [[ -n "$NBDDEV" ]] || die "No free /dev/nbdX device found."
    for _ in {1..50}; do [[ "$(cat "/sys/block/${NBDDEV##*/}/size")" != "0" ]] && break; sleep 0.1; done
    TARGET_DISK="$NBDDEV"
else
    if [[ -z "$TEMP_DIR" ]]; then TEMP_DIR="$OUT_DIR"; fi
    mkdir -p -- "$TEMP_DIR"
    RAW_TMP="$(realpath -m -- "$TEMP_DIR")/.$(basename -- "$OUTPUT").$$.raw"
    check_space "$TEMP_DIR" "$(( SIZE_ON_DISK + 256 * 1024 * 1024 ))" "the temporary raw image"
    if [[ "$(df -P -- "$TEMP_DIR" | awk 'NR==2{print $1}')" == "$(df -P -- "$OUT_DIR" | awk 'NR==2{print $1}')" ]]; then
        check_space "$OUT_DIR" "$(( SIZE_ON_DISK * 2 + 512 * 1024 * 1024 ))" "the raw image plus the VHDX"
    else
        check_space "$OUT_DIR" "$need_bytes" "the VHDX"
    fi

    info "Creating temporary sparse image: $RAW_TMP"
    truncate -s "${SIZE_MB}M" -- "$RAW_TMP"
    TARGET_DISK="$RAW_TMP"
fi

# ---------- Partition (MBR, one primary NTFS partition) ----------
info "Partitioning ..."
printf 'label: dos\nstart=%d, type=7\n' "$PART_START_SECTOR" |
    sfdisk --quiet --wipe always --no-reread --no-tell-kernel "$TARGET_DISK" >/dev/null

# Map just the partition through a loop device (no partition scanning needed)
LOOPDEV=$(losetup --find --show --offset "$PART_OFFSET" --sizelimit "$PART_BYTES" -- "$TARGET_DISK")

# ---------- Format NTFS ----------
info "Formatting NTFS (label \"$LABEL\") ..."
mkntfs -Q -F -q -L "$LABEL" -c "$CLUSTER" -s 512 \
       -p "$PART_START_SECTOR" -H 255 -S 63 "$LOOPDEV"

# ---------- Mount ----------
MNT=$(mktemp -d /tmp/vhdx_mnt.XXXXXX)
if [[ "$NTFS_MOUNT" == "ntfs-3g" ]]; then
    ntfs-3g -o rw,noatime,big_writes "$LOOPDEV" "$MNT" 2>/dev/null || ntfs-3g -o rw,noatime "$LOOPDEV" "$MNT"
else
    mount -t ntfs3 -o rw,noatime "$LOOPDEV" "$MNT"
fi
if [[ "$NTFS_MOUNT" == "ntfs-3g" ]]; then
    for p in $(pgrep -x ntfs-3g); do
        tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -qF -- " $MNT" && NTFS_PID=$p
    done
fi
ok "Mounted at $MNT ($NTFS_MOUNT)"
info "Press Ctrl+C at any time to cancel; the unfinished VHDX is deleted automatically."

# ---------- Copy ----------
if [[ $CONTENTS_ONLY -eq 1 ]]; then
    TARGET="$MNT"
else
    TARGET="$MNT/$FOLDER_NAME"
    mkdir -p -- "$TARGET"
fi

if [[ $CONTENTS_ONLY -eq 1 ]]; then info "Copying contents to the VHDX root ..."; else info "Copying into folder '$FOLDER_NAME' on the VHDX ..."; fi
if [[ $HAVE_RSYNC -eq 1 ]]; then
    # -r recursive, -t timestamps. No -l: symlinks are skipped (Windows can't use them anyway).
    # No owner/group/perms: NTFS without user mapping can't store Linux permissions.
    # --no-inc-recursive: list all files first so the progress percentage and ETA are stable.
    set +e
    rsync -rt --no-perms --no-owner --no-group --no-inc-recursive --info=progress2 -- "$SRC/" "$TARGET/"
    rc=$?
    set -e
    case $rc in
        0)  ;;
        24) warn "Some source files vanished during the copy (rsync exit 24)." ;;
        *)  die "rsync reported errors (exit code $rc). The VHDX may be too small or some files failed to copy." ;;
    esac
else
    warn "rsync not found, using cp."
    cp -r --preserve=timestamps -- "$SRC/." "$TARGET/" || die "cp reported errors."
fi
ok "Copy finished."

# ---------- Unmount / finalize (with live status) ----------
# Data rsync "finished" may still sit in RAM; it has to reach the disk before detaching.
if [[ -n "$NBDDEV" ]]; then STAT_DEV="${NBDDEV##*/}"; else STAT_DEV="${LOOPDEV##*/}"; fi
info "Writing remaining data to the VHDX and unmounting (Ctrl+C here cancels and deletes the VHDX) ..."

umount "$MNT" &
_pid=$!
wait_status "$_pid" "Unmounting"
wait "$_pid" || die "Unmount failed."
# ntfs-3g keeps writing for a moment after umount returns; wait for it to exit
if [[ -n "$NTFS_PID" ]]; then
    wait_status "$NTFS_PID" "Finishing ntfs-3g"
fi
NTFS_PID=""
rmdir "$MNT"; MNT=""

blockdev --flushbufs "$LOOPDEV" &
_pid=$!; wait_status "$_pid" "Flushing $LOOPDEV"; wait "$_pid" || true
losetup -d "$LOOPDEV"; LOOPDEV=""

if [[ "$METHOD" == "nbd" ]]; then
    blockdev --flushbufs "$NBDDEV" &
    _pid=$!; wait_status "$_pid" "Flushing $NBDDEV"; wait "$_pid" || true
    qemu-nbd -d "$NBDDEV" >/dev/null; NBDDEV=""
else
    info "Converting raw image to VHDX ($SUBFORMAT): $OUTPUT"
    CREATED_OUTPUT=1
    convert_with_status "$RAW_TMP" "$OUTPUT"
    rm -f -- "$RAW_TMP"; RAW_TMP=""
fi

SUCCESS=1
give_to_user "$OUTPUT"
ok "Done: $OUTPUT  ($(du -h --apparent-size -- "$OUTPUT" | cut -f1) file, ${SIZE_MB} MB maximum)"
ok "Copy it to Windows and double-click it to mount."
VHDX_FROM_FOLDER_END
chmod +x "$HOME/bin/vhdx_from_folder.sh"

# ---------- mc: skin + shadows ----------
echo "[4/8] mc skin and shadows"
MC_INI="$MC_CONF/ini"
[ -f "$MC_INI" ] || printf '[Midnight-Commander]\n' > "$MC_INI"
grep -q '^\[Midnight-Commander\]' "$MC_INI" || sed -i '1i [Midnight-Commander]' "$MC_INI"

# set_mc_opt_in <section> <key> <value>: set a key inside one [section] of mc's ini
# (adds the key, or the whole section, if missing; other sections are left alone)
set_mc_opt_in() {
    local tmp; tmp=$(mktemp)
    awk -v sec="[$1]" -v key="$2" -v val="$3" '
        # blank lines inside the section are held back, so a new key goes
        # right after the last setting of the section, not after the gap
        function flush() { if (insec && !done) { print key "=" val; done = 1 } }
        function blanks() { while (nb > 0) { print ""; nb-- } }
        /^\[.*\][[:space:]]*$/ { flush(); blanks(); insec = ($0 == sec); if (insec) seen = 1; print; next }
        insec && /^[[:space:]]*$/ { nb++; next }
        insec && index($0, key "=") == 1 { blanks(); if (!done) { print key "=" val; done = 1 } next }
        { blanks(); print }
        END { flush(); blanks(); if (!seen) { print ""; print sec; print key "=" val } }
    ' "$MC_INI" > "$tmp" && cat "$tmp" > "$MC_INI"
    rm -f "$tmp"
}
set_mc_opt() { set_mc_opt_in Midnight-Commander "$1" "$2"; }
set_mc_opt skin yadt256-defbg
set_mc_opt shadows false
# Copy/move: count files first, so there's an overall progress bar, file count and ETA
set_mc_opt file_op_compute_totals true
set_mc_opt verbose true
# Panel options: Lynx-like motion (Left = parent folder, Right = enter folder)
set_mc_opt_in Panels navigate_with_arrows true
ls /usr/share/mc/skins/ 2>/dev/null | grep -q '^yadt256-defbg' \
    || echo "WARNING: skin yadt256-defbg not found, check: ls /usr/share/mc/skins/ | grep yadt"

# ---------- mc: hotlist ----------
echo "[5/8] mc hotlist"
for HOTLIST in "$MC_DATA/hotlist" "$MC_CONF/hotlist"; do
    touch "$HOTLIST"
    grep -q 'URL "/mnt"' "$HOTLIST" || echo 'ENTRY "/mnt" URL "/mnt"' >> "$HOTLIST"
    grep -qF "URL \"$HOME\"" "$HOTLIST" || echo "ENTRY \"~\" URL \"$HOME\"" >> "$HOTLIST"
    grep -q 'URL "/mnt/vhdx"' "$HOTLIST" || echo 'ENTRY "/mnt/vhdx (mounted disk images)" URL "/mnt/vhdx"' >> "$HOTLIST"
    grep -q 'URL "/mnt/iso"' "$HOTLIST" || echo 'ENTRY "/mnt/iso (mounted ISO images)" URL "/mnt/iso"' >> "$HOTLIST"
done

# ---------- mc: extension file (add only what's missing) ----------
echo "[6/8] mc extension file"
MC_EXT="$MC_CONF/mc.ext.ini"
[ -f "$MC_EXT" ] || printf '[mc.ext.ini]\nVersion=4.0\n' > "$MC_EXT"
EXT_SKIPPED=0

# add_ext <section-name> <.ext> <open-command> [view-command] [nocase]
# Adds a section only if the extension isn't already handled (by section name or Shell= line)
add_ext() {
    local name="$1" ext="$2" open="$3" view="${4:-}" nocase="${5:-}" esc block tmp
    esc="${ext//./\\.}"
    if grep -qF "[$name]" "$MC_EXT" \
       || grep -qiE "^Shell=$esc[[:space:]]*$" "$MC_EXT"; then
        EXT_SKIPPED=$(( EXT_SKIPPED + 1 ))
        return
    fi
    block=$(printf '\n[%s]\nShell=%s' "$name" "$ext")
    [ -n "$nocase" ] && block+=$(printf '\nShellIgnoreCase=true')
    block+=$(printf '\nOpen=%s' "$open")
    [ -n "$view" ] && block+=$(printf '\nView=%s' "$view")
    if grep -q '^\[Default\]' "$MC_EXT"; then
        # entries after [Default] would never match, so insert before it
        tmp=$(mktemp)
        awk -v blk="$block" '/^\[Default\]/ && !done { print blk; print ""; done=1 } { print }' "$MC_EXT" > "$tmp"
        mv "$tmp" "$MC_EXT"
    else
        printf '%s\n' "$block" >> "$MC_EXT"
    fi
    echo "  added $ext"
}

# Windows games
# setsid -f: detached from mc's terminal, so output doesn't cover the panels
# (it goes to ~/.cache/gamescope.log) and the game keeps running if mc is closed
add_ext exe         .exe  '~/bin/umu-gamescope %f' '' nocase
# Batch files (e.g. GOG DOS games starting DOSBox): run the same way as .exe
add_ext bat         .bat  '~/bin/umu-gamescope %f' '' nocase
add_ext cmd         .cmd  '~/bin/umu-gamescope %f' '' nocase

# Upgrade .exe launchers from older versions (fixed 4K gamescope, or the detached
# umu-gamescope call) in any section, e.g. [exe] and [exe-upper]. umu-gamescope now runs in
# mc's terminal so it can ask which monitor to use; it detaches the game itself.
if grep -qE '^Open=(.*gamescope .*umu-run-wrapper|setsid -f ~/bin/umu-gamescope)' "$MC_EXT"; then
    sed -i -E 's#^Open=(.*gamescope .*umu-run-wrapper|setsid -f ~/bin/umu-gamescope).*$#Open=~/bin/umu-gamescope %f#' "$MC_EXT"
    echo "  updated .exe launcher(s): gamescope uses the right monitor's resolution"
fi
# Virtual disks: Enter mounts read-only at /mnt/vhdx/<name>; Enter again offers to unmount
add_ext vhdx        .vhdx '~/bin/vhdx-mount %f' '' nocase
add_ext vhd         .vhd  '~/bin/vhdx-mount %f' '' nocase
# ROMs
add_ext pce         .pce  'retroarch -L /usr/lib/libretro/mednafen_pce_libretro.so %f &'
add_ext cdi         .cdi  'retroarch -L /usr/lib/libretro/flycast_libretro.so %f &'
# HTML in Firefox
add_ext html-firefox .html 'firefox %f &' '' nocase
add_ext htm-firefox  .htm  'firefox %f &' '' nocase
# Archives (browse as folders, F3 lists contents)
add_ext 7zip        .7z   '%cd %p/u7z://'  '%view{ascii} /usr/lib/mc/ext.d/archive.sh view 7z'  nocase
add_ext zip         .zip  '%cd %p/uzip://' '%view{ascii} /usr/lib/mc/ext.d/archive.sh view zip' nocase
add_ext rar         .rar  '%cd %p/u7z://'  '%view{ascii} /usr/lib/mc/ext.d/archive.sh view rar' nocase

# add_group <group> "<ext ext ...>" <open-command> [view-command]
# one case-insensitive entry per extension; existing handlers are skipped
add_group() {
    local group="$1" list="$2" open="$3" view="${4:-}" e
    for e in $list; do
        add_ext "$group-${e//./_}" ".$e" "$open" "$view" nocase
    done
}

# Tar archives (browse as folders)
add_group tar "tar tar.gz tgz tar.bz2 tbz2 tar.xz txz tar.zst tzst tar.lz4 tar.lz tlz tar.lzma tar.lzo tar.Z taz" '%cd %p/utar://'
# More archive formats, opened through 7-Zip (F3 lists the contents)
add_group archive7z "cab arj lzh lha cpio wim xar dmg msi chm rpm zipx" '%cd %p/u7z://' '%view{ascii} 7z l %f'
# Zip-based formats (Java, Android, Firefox add-ons, iOS, NuGet, Python wheels)
add_group zipbased "jar war apk xpi ipa nupkg whl" '%cd %p/uzip://' '%view{ascii} unzip -l %f'
# Single compressed files: Enter shows the decompressed content, F2 -> X decompresses
# (after the tar entries above, so .tar.gz etc. still open as folders)
add_ext gzip-single  .gz   '%view{ascii} gzip -dc %f'  '' nocase
add_ext bzip2-single .bz2  '%view{ascii} bzip2 -dc %f' '' nocase
add_ext xz-single    .xz   '%view{ascii} xz -dc %f'    '' nocase
add_ext zstd-single  .zst  '%view{ascii} zstd -dcq %f' '' nocase
add_ext lz4-single   .lz4  '%view{ascii} lz4 -dc %f'   '' nocase
add_ext lzma-single  .lzma '%view{ascii} xz --format=lzma -dc %f' '' nocase
add_ext lzip-single  .lz   '%view{ascii} lzip -dc %f'  '' nocase
add_ext compress-single .Z '%view{ascii} gzip -dc %f'
# Disc images and packages
# ISO images: Enter mounts read-only at /mnt/iso/<name>; Enter again offers to unmount.
# Older versions opened ISOs as a virtual folder inside mc: switch those to mounting first,
# then add the entry only if there's none yet.
if grep -qE '^Open=%cd %p/iso9660://[[:space:]]*$' "$MC_EXT"; then
    sed -i -E 's#^Open=%cd %p/iso9660://[[:space:]]*$#Open=~/bin/vhdx-mount %f#' "$MC_EXT"
    echo "  updated .iso: Enter now mounts it at /mnt/iso"
fi
add_group iso "iso" '~/bin/vhdx-mount %f'
add_group deb "deb" '%cd %p/deb://'

# Documents: PDF, e-books, Office, OpenDocument
add_group pdf    "pdf djvu epub cbz"                       'xdg-open %f &'
add_group office "doc docx xls xlsx ppt pptx odt ods odp rtf csv" 'xdg-open %f &'

# Images, video, audio, torrents
add_group image  "jpg jpeg png gif webp bmp svg tif tiff avif heic" 'xdg-open %f &'
add_group video  "mkv mp4 avi webm mov wmv flv m4v mpg mpeg"        'xdg-open %f &'
add_group audio  "mp3 flac ogg opus wav m4a aac wma"                'xdg-open %f &'
add_group torrent "torrent" 'xdg-open %f &'

# Markdown: Enter opens it in mc's internal text viewer (same as F3); F4 still edits
add_group markdown "md markdown" '%view{ascii}'

# Windows .url / Linux .desktop-style internet shortcuts: open the URL in the default browser
add_ext url .url 'xdg-open "$(grep -m1 -i "^URL=" %f | cut -d= -f2- | tr -d "\r")" &' '' nocase
[ "$EXT_SKIPPED" -gt 0 ] && echo "  already set up (left unchanged): $EXT_SKIPPED file type(s)"

# ---------- mc: user menu (VirusTotal, launcher, disk images) ----------
MC_MENU="$MC_CONF/menu"
if [ ! -f "$MC_MENU" ]; then
    for f in /etc/mc/mc.menu /usr/share/mc/mc.menu; do
        [ -f "$f" ] && cp "$f" "$MC_MENU" && break
    done
    touch "$MC_MENU"
fi
if ! grep -q 'virustotal.com' "$MC_MENU"; then
    printf '\nV       Open current file on VirusTotal\n\txdg-open "https://www.virustotal.com/gui/file/$(sha256sum %%f | cut -d" " -f1)" &\n' >> "$MC_MENU"
fi
if ! grep -qE 'umu-run-wrapper|umu-gamescope' "$MC_MENU"; then
    printf '\nW       Run .exe with gamescope + umu\n\t%s\n' '~/bin/umu-gamescope %f' >> "$MC_MENU"
fi
# Earlier versions could add the W entry more than once: keep only the first one
if [ "$(grep -c '^W       Run .exe with gamescope' "$MC_MENU")" -gt 1 ]; then
    awk '
        /^W       Run \.exe with gamescope/ { if (seen++) { skip = 1; next } }
        skip && /^[ \t]/ { next }
        skip && /^$/ { skip = 0; next }
        { skip = 0; print }
    ' "$MC_MENU" > "$MC_MENU.tmp" && mv "$MC_MENU.tmp" "$MC_MENU"
    echo "  removed duplicate W menu entries"
fi
# Upgrade the W entry from older versions to the current umu-gamescope call
sed -i -E 's#^([[:space:]]+)(.*gamescope .*umu-run-wrapper|setsid -f ~/bin/umu-gamescope).*$#\1~/bin/umu-gamescope %f#' "$MC_MENU"
# Disk images: each entry is checked separately, so re-running adds only what's missing
add_menu() {   # <marker> <hotkey + title> <command>
    grep -qF -- "$1" "$MC_MENU" && return
    printf '\n%s\n\t%s\n' "$2" "$3" >> "$MC_MENU"
}
add_menu 'vhdx-mount %f' \
    'O       Open disk image or ISO (mount read-only and go into it)' '~/bin/vhdx-mount %f'
add_menu 'vhdx-mount --rw' \
    'M       Mount disk image read-write and go into it (.vhdx/.vhd)' '~/bin/vhdx-mount --rw %f'
sed -i 's/^M       Mount disk image read-write (\.vhdx\/\.vhd)$/M       Mount disk image read-write and go into it (.vhdx\/.vhd)/' "$MC_MENU"
add_menu 'vhdx-mount -u %f' \
    'D       Unmount this disk image or ISO' '~/bin/vhdx-mount -u %f'
add_menu 'vhdx-mount -u --all' \
    'U       Unmount all disk images and ISOs (/mnt/vhdx, /mnt/iso)' '~/bin/vhdx-mount -u --all'
# Older U entry had its own "Press any key" (the helper now pauses itself): drop the extra one
sed -i 's|^\([[:space:]]*~/bin/vhdx-mount -u --all\); read -rsn1 -p "Press any key\.\.\."$|\1|' "$MC_MENU"
# Update older menu titles (the commands themselves are unchanged)
sed -i -E 's/^U       Unmount all disk images( \(everything in \/mnt\/vhdx\))?$/U       Unmount all disk images and ISOs (\/mnt\/vhdx, \/mnt\/iso)/' "$MC_MENU"
sed -i 's/^D       Unmount (detach) this disk image$/D       Unmount this disk image or ISO/' "$MC_MENU"
# Pack the folder under the cursor into <folder>.vhdx next to it (shown only on folders)
if ! grep -qF 'vhdx_from_folder.sh' "$MC_MENU"; then
    printf '\n+ t d\nC       Create VHDX from this folder\n\t%s\n' \
        'if [ %f = ".." ]; then echo "Put the cursor on a folder first."; else sudo ~/bin/vhdx_from_folder.sh %f; fi; read -rsn1 -p "Press any key to return..."' >> "$MC_MENU"
fi
# Remove the per-game "R" entry from a short-lived version, if present
if grep -qF 'umu-game-runtimes' "$MC_MENU"; then
    awk '
        /^\+ f \*\.exe/ { held = $0; next }
        /^R  .*winetricks/ { drop = 1; held = ""; next }
        drop && /^[ \t]/ { next }
        { drop = 0; if (held != "") { print held; held = "" } print }
    ' "$MC_MENU" > "$MC_MENU.tmp" && mv "$MC_MENU.tmp" "$MC_MENU"
fi
# Extract the archive under the cursor into the other panel's folder (shown only on archives)
if ! grep -qF 'mc-extract' "$MC_MENU"; then
    printf '\n%s\nX       Extract archive to the other panel\x27s folder\n\t%s\n' \
        '+ f *.rar | f *.RAR | f *.zip | f *.ZIP | f *.7z | f *.7Z | f *.001 | f *.tar | f *.tar.* | f *.tgz | f *.tbz2 | f *.txz | f *.tzst | f *.tlz | f *.taz | f *.TAR* | f *.cab | f *.CAB | f *.arj | f *.ARJ | f *.lzh | f *.LZH | f *.lha | f *.cpio | f *.wim | f *.xar | f *.dmg | f *.msi | f *.MSI | f *.chm | f *.rpm | f *.zipx | f *.jar | f *.war | f *.apk | f *.xpi | f *.ipa | f *.nupkg | f *.whl | f *.gz | f *.bz2 | f *.xz | f *.zst | f *.lz4 | f *.lzma | f *.lz | f *.lzo | f *.Z' \
        '~/bin/mc-extract %f %D' >> "$MC_MENU"
fi
# Older X entries listed fewer archive types: replace that condition line
sed -i 's#^+ f \*\.rar | f \*\.RAR | f \*\.zip .* f \*\.TAR\*$#'"$(printf '%s' '+ f *.rar | f *.RAR | f *.zip | f *.ZIP | f *.7z | f *.7Z | f *.001 | f *.tar | f *.tar.* | f *.tgz | f *.tbz2 | f *.txz | f *.tzst | f *.tlz | f *.taz | f *.TAR* | f *.cab | f *.CAB | f *.arj | f *.ARJ | f *.lzh | f *.LZH | f *.lha | f *.cpio | f *.wim | f *.xar | f *.dmg | f *.msi | f *.MSI | f *.chm | f *.rpm | f *.zipx | f *.jar | f *.war | f *.apk | f *.xpi | f *.ipa | f *.nupkg | f *.whl | f *.gz | f *.bz2 | f *.xz | f *.zst | f *.lz4 | f *.lzma | f *.lz | f *.lzo | f *.Z' | sed 's/[#&*]/\\&/g')"'#' "$MC_MENU"
# Zip the selected files/folders (or the one under the cursor) into the other panel's folder
add_menu 'mc-zip' \
    "Z       Zip selected (or this) into the other panel's folder" '~/bin/mc-zip %D %s'
# Drop files from other apps (file manager, browser) into mc's current folder
add_menu 'mc-drop' \
    'I       Drop files here from other apps (dragon-drop)' '~/bin/mc-drop %d'
# Drag tagged files (or the file under the cursor) into a browser upload page
add_menu 'dragon-drop' \
    'G       Drag selected files to browser (dragon-drop)' 'setsid -f dragon-drop -a -x %s >/dev/null 2>&1 </dev/null'

# ---------- Packages (last, non-fatal) ----------
echo "[7/8] Installing packages"
PKGS=(retroarch umu-launcher mangohud gamescope mc vulkan-tools firefox 7zip unzip xdg-utils
      xz zstd bzip2 qemu-img ntfs-3g psmisc rsync xorg-xrandr python
      zip cabextract lhasa arj cpio lz4 lzip lzop)
# "libretro" is a package group: list its members, so each can be checked on its own
mapfile -t GROUP_PKGS < <(pacman -Sgq libretro 2>/dev/null)
(( ${#GROUP_PKGS[@]} )) || echo "WARNING: package group 'libretro' not found (sync the database: sudo pacman -Sy)"
mapfile -t PKGS < <(printf '%s\n' "${PKGS[@]}" "${GROUP_PKGS[@]}" | sort -u)
# pacman -T prints only the packages that aren't installed yet
mapfile -t MISSING < <(pacman -T "${PKGS[@]}" 2>/dev/null)
if (( ${#MISSING[@]} )); then
    echo "  installing ${#MISSING[@]} missing package(s): ${MISSING[*]}"
    sudo pacman -S --needed --noconfirm "${MISSING[@]}" \
        || echo "WARNING: pacman failed, check the package names"
else
    echo "  all ${#PKGS[@]} packages already installed"
fi

# dragon-drop is in the AUR: install it with an AUR helper if one is available
if ! command -v dragon-drop >/dev/null; then
    if command -v yay >/dev/null; then
        yay -S --needed --noconfirm dragon-drop || echo "WARNING: could not install dragon-drop"
    elif command -v paru >/dev/null; then
        paru -S --needed --noconfirm dragon-drop || echo "WARNING: could not install dragon-drop"
    else
        echo "NOTE: dragon-drop is in the AUR; install it with your AUR helper (e.g. yay -S dragon-drop)"
    fi
fi

# ---------- Windows runtimes in the shared Proton prefix (winetricks) ----------
# Some games need .NET, Visual C++ runtimes or core fonts. They go into the one prefix
# all games share (~/Games/umu/umu-default), always with GE-Proton. umu-tricks checks
# winetricks' own list of installed packages and installs only the missing ones.
#   MC_CONFIG_WINETRICKS=0 ./mc_config.sh   skip this step
echo "[8/8] Windows runtimes in the Proton prefix (winetricks)"
WT_VERBS="dotnet48 vcrun2005 vcrun2008 vcrun2010 vcrun2012 vcrun2013 vcrun2022 d3dx9 d3dcompiler_47 openal corefonts"
if [ "${MC_CONFIG_WINETRICKS:-auto}" = 0 ]; then
    echo "  skipped (MC_CONFIG_WINETRICKS=0)"
elif ! command -v umu-run >/dev/null; then
    echo "  skipped: umu-run not found"
else
    # shellcheck disable=SC2086
    "$HOME/bin/umu-tricks" --quiet $WT_VERBS \
        || echo "  WARNING: some runtimes are missing; they will be tried again next time"
fi
rm -f "$HOME/Games/umu/umu-default/.mc_config_winetricks"   # marker of older versions, no longer used

# ---------- Verify ----------
echo
echo "---- Check ----"
[ -x "$HOME/bin/umu-run-wrapper" ] && echo "OK wrapper" || echo "MISSING wrapper"
[ -x "$HOME/bin/umu-gamescope" ] && echo "OK umu-gamescope" || echo "MISSING umu-gamescope"
[ -x "$HOME/bin/umu-tricks" ] && echo "OK umu-tricks" || echo "MISSING umu-tricks"
[ -x "$HOME/bin/vhdx-mount" ] && echo "OK vhdx-mount" || echo "MISSING vhdx-mount"
[ -x "$HOME/bin/mc-extract" ] && echo "OK mc-extract" || echo "MISSING mc-extract"
[ -x "$HOME/bin/mc-drop" ] && echo "OK mc-drop" || echo "MISSING mc-drop"
[ -x "$HOME/bin/mc-zip" ] && echo "OK mc-zip" || echo "MISSING mc-zip"
[ -x "$HOME/bin/vhdx_from_folder.sh" ] && echo "OK vhdx_from_folder.sh" || echo "MISSING vhdx_from_folder.sh"
grep -q '^\[vhdx\]' "$MC_EXT" && echo "OK mc.ext.ini [vhdx]" || echo "MISSING [vhdx]"
command -v qemu-nbd >/dev/null && echo "OK qemu-nbd" || echo "MISSING qemu-nbd"
grep -q '^\[exe\]' "$MC_EXT" && echo "OK mc.ext.ini [exe]" || echo "MISSING [exe]"
command -v umu-run >/dev/null && echo "OK umu-run" || echo "MISSING umu-run"
command -v gamescope >/dev/null && echo "OK gamescope" || echo "MISSING gamescope"
command -v mangohud >/dev/null && echo "OK mangohud" || echo "MISSING mangohud"
command -v dragon-drop >/dev/null && echo "OK dragon-drop" || echo "MISSING dragon-drop (AUR)"
WT_HAVE=$("$HOME/bin/umu-tricks" --list 2>/dev/null)
WT_MISS=""; for v in $WT_VERBS; do printf '%s\n' $WT_HAVE | grep -qxF "$v" || WT_MISS="$WT_MISS $v"; done
[ -z "$WT_MISS" ] && echo "OK winetricks runtimes" || echo "MISSING winetricks runtimes:$WT_MISS (see step 8)"
echo "mc version: $(mc --version | head -n1)"
echo "Done. Fully quit mc (F10) and start it again."
