#!/bin/bash
# No "set -e": one failing step must not skip the rest

MC_CONF="$HOME/.config/mc"
MC_DATA="$HOME/.local/share/mc"
mkdir -p "$MC_CONF" "$MC_DATA" "$HOME/bin" "$HOME/.cache"

# ---------- umu-run wrapper ----------
echo "[1/6] Creating umu-run wrapper"
cat > "$HOME/bin/umu-run-wrapper" << 'UMU_WRAPPER_END'
#!/bin/bash
LOG="$HOME/.cache/umu-run-wrapper.log"
exec >>"$LOG" 2>&1
echo "=== $(date) : $*"

# mc escapes spaces etc. with backslashes; strip them
CLEAN_PATH=$(echo "$1" | sed 's/\\//g')
CLEAN_PATH=$(realpath "$CLEAN_PATH")

export PROTONPATH=GE-Proton
export PRESSURE_VESSEL_FILESYSTEMS_RW=/mnt
cd "$(dirname "$CLEAN_PATH")" || exit 1

exec mangohud umu-run "$CLEAN_PATH"
UMU_WRAPPER_END
chmod +x "$HOME/bin/umu-run-wrapper"

# ---------- vhdx-mount helper ----------
echo "[2/6] Creating vhdx-mount helper"
cat > "$HOME/bin/vhdx-mount" << 'VHDX_MOUNT_END'
#!/bin/bash
# vhdx-mount - mount VHDX/VHD disk images (NTFS) so games can run from them.
#
#   vhdx-mount FILE          Mount FILE read-only at /mnt/vhdx/<name>
#                            (if it's already mounted, offers to unmount it)
#   vhdx-mount --rw FILE     Mount read-write
#   vhdx-mount -u FILE       Unmount FILE
#   vhdx-mount -u --all      Unmount every image mounted with this tool
#   vhdx-mount -l            List mounted images
#
# Works for images on local disks and on NAS shares (NFS, CIFS/SMB, even gvfs):
# file locking is turned off (network shares often don't support it), and when
# root can't read the file (NFS root_squash, gvfs), the image is served as your
# own user and root only attaches the block device.

set -u
BASE=/mnt/vhdx
STATE="$HOME/.cache/vhdx-mount"
mkdir -p "$STATE"

pause() {
    if [[ -t 0 && -z "${VHDX_NO_PAUSE:-}" ]]; then
        read -rsn1 -p "Press any key to return..." || true
        echo
    fi
}
die()  { echo "ERROR: $*" >&2; pause; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "'$1' not found. Install it: sudo pacman -S $2"; }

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
    if [[ -n "$MP" ]] && mountpoint -q "$MP"; then
        if ! sudo umount "$MP"; then
            echo "The image is still in use. Close the game (and any shell/mc panel inside $MP) first."
            command -v fuser >/dev/null && sudo fuser -vm "$MP" 2>&1 | head -n 15
            return 1
        fi
    fi
    [[ -n "$MP" ]] && sudo rmdir "$MP" 2>/dev/null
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
    if release; then
        rm -f -- "$1"
        echo "Unmounted: $FILE"
        return 0
    fi
    return 1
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

state_for() {   # image path -> state file path
    local name; name=$(basename -- "$1"); name=${name%.*}
    printf '%s/%s.state' "$STATE" "$name"
}

mount_image() {
    local mode=$1 arg=$2 fmt name st part start i fstype mopts reply
    FILE=$(resolve_file "$arg") || exit 1
    case "${FILE,,}" in
        *.vhdx) fmt=vhdx ;;
        *.vhd)  fmt=vpc ;;
        *)      die "Not a .vhdx or .vhd file: $FILE" ;;
    esac
    name=$(basename -- "$FILE"); name=${name%.*}
    st=$(state_for "$FILE")

    # Already mounted? Offer to unmount (so Enter in mc toggles).
    if [[ -f "$st" ]]; then
        local want="$FILE"
        load_state "$st"
        if [[ -n "$MP" ]] && mountpoint -q "$MP"; then
            if [[ "$FILE" != "$want" ]]; then
                die "Another image with the same name is mounted at $MP ($FILE)."
            fi
            echo "Already mounted at: $MP ($MODE)"
            if [[ -t 0 ]]; then
                read -rn1 -p "Unmount it now? [y/N] " reply; echo
                if [[ "$reply" == [yY] ]]; then unmount_state "$st"; fi
            fi
            pause; exit 0
        fi
        release >/dev/null 2>&1      # leftovers from an earlier session
        rm -f -- "$st"
        FILE="$want"
    fi

    need qemu-nbd qemu-img
    sudo -v || die "sudo is needed to attach and mount the image."

    MP="$BASE/$name"; NBD=""; LOOP=""; SERVER_PID=""; SOCK=""; MODE=$mode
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

    echo "Attaching $(basename -- "$FILE") ..."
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

    sudo mkdir -p "$MP"
    mopts="$mode,uid=$(id -u),gid=$(id -g)"
    fstype=""
    if sudo mount -t ntfs3 -o "$mopts" "$part" "$MP" 2>/dev/null; then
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

    echo
    echo "Mounted: $FILE"
    echo "     at: $MP   ($([[ $mode == ro ]] && echo read-only || echo read-write), $fstype)"
    echo "Press Enter on the .vhdx again (or run: vhdx-mount -u \"$FILE\") to unmount."
    pause
}

# ---------- main ----------
MODE_ARG=ro
case "${1:-}" in
    -h|--help|"")
        sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -l|--list)
        list_mounts; exit 0 ;;
    -u|--unmount)
        [[ -n "${2:-}" ]] || die "Usage: vhdx-mount -u FILE | --all"
        if [[ "$2" == "--all" ]]; then
            rc=0
            for st in "$STATE"/*.state; do
                [[ -e "$st" ]] || continue
                unmount_state "$st" || rc=1
            done
            exit $rc
        fi
        f=$(resolve_file "$2") || exit 1
        st=$(state_for "$f")
        [[ -f "$st" ]] || die "Not mounted by vhdx-mount: $f"
        unmount_state "$st"; rc=$?
        pause; exit $rc ;;
    --rw)
        MODE_ARG=rw; shift ;;
esac
[[ -n "${1:-}" ]] || die "No file given."
mount_image "$MODE_ARG" "$1"
VHDX_MOUNT_END
chmod +x "$HOME/bin/vhdx-mount"

# ---------- mc: skin + shadows ----------
echo "[3/6] mc skin and shadows"
MC_INI="$MC_CONF/ini"
[ -f "$MC_INI" ] || printf '[Midnight-Commander]\n' > "$MC_INI"
grep -q '^\[Midnight-Commander\]' "$MC_INI" || sed -i '1i [Midnight-Commander]' "$MC_INI"

set_mc_opt() {
    if grep -q "^$1=" "$MC_INI"; then
        sed -i "s|^$1=.*|$1=$2|" "$MC_INI"
    else
        sed -i "/^\[Midnight-Commander\]/a $1=$2" "$MC_INI"
    fi
}
set_mc_opt skin yadt256-defbg
set_mc_opt shadows false
ls /usr/share/mc/skins/ 2>/dev/null | grep -q '^yadt256-defbg' \
    || echo "WARNING: skin yadt256-defbg not found, check: ls /usr/share/mc/skins/ | grep yadt"

# ---------- mc: hotlist ----------
echo "[4/6] mc hotlist"
for HOTLIST in "$MC_DATA/hotlist" "$MC_CONF/hotlist"; do
    touch "$HOTLIST"
    grep -q 'URL "/mnt"' "$HOTLIST" || echo 'ENTRY "/mnt" URL "/mnt"' >> "$HOTLIST"
    grep -qF "URL \"$HOME\"" "$HOTLIST" || echo "ENTRY \"~\" URL \"$HOME\"" >> "$HOTLIST"
    grep -q 'URL "/mnt/vhdx"' "$HOTLIST" || echo 'ENTRY "/mnt/vhdx (mounted disk images)" URL "/mnt/vhdx"' >> "$HOTLIST"
done

# ---------- mc: extension file (add only what's missing) ----------
echo "[5/6] mc extension file"
MC_EXT="$MC_CONF/mc.ext.ini"
[ -f "$MC_EXT" ] || printf '[mc.ext.ini]\nVersion=4.0\n' > "$MC_EXT"

# add_ext <section-name> <.ext> <open-command> [view-command] [nocase]
# Adds a section only if the extension isn't already handled (by section name or Shell= line)
add_ext() {
    local name="$1" ext="$2" open="$3" view="${4:-}" nocase="${5:-}" esc block tmp
    esc="${ext//./\\.}"
    if grep -qF "[$name]" "$MC_EXT" \
       || grep -qiE "^Shell=$esc[[:space:]]*$" "$MC_EXT"; then
        echo "  skip $ext (already present)"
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
add_ext exe         .exe  'setsid -f gamescope -W 3840 -H 2160 -f -- ~/bin/umu-run-wrapper %f >>~/.cache/gamescope.log 2>&1 </dev/null' '' nocase

# Upgrade launcher entries from older versions of this script, in every section
# (e.g. [exe] and [exe-upper]); your gamescope options are kept
if grep -E '^Open=\(.*umu-run-wrapper.*&\)[[:space:]]*$' "$MC_EXT" | grep -qv setsid; then
    sed -i -E '/^Open=.*umu-run-wrapper/{/setsid/!s#^Open=\((.*) &\)[[:space:]]*$#Open=setsid -f \1 >>~/.cache/gamescope.log 2>\&1 </dev/null#}' "$MC_EXT"
    echo "  updated .exe launcher(s): output no longer covers mc"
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
add_group tar "tar tar.gz tgz tar.bz2 tbz2 tar.xz txz tar.zst tzst" '%cd %p/utar://'
# Disc images and packages
add_group iso "iso" '%cd %p/iso9660://'
add_group deb "deb" '%cd %p/deb://'

# Documents: PDF, e-books, Office, OpenDocument
add_group pdf    "pdf djvu epub cbz"                       'xdg-open %f &'
add_group office "doc docx xls xlsx ppt pptx odt ods odp rtf csv" 'xdg-open %f &'

# Images, video, audio, torrents
add_group image  "jpg jpeg png gif webp bmp svg tif tiff avif heic" 'xdg-open %f &'
add_group video  "mkv mp4 avi webm mov wmv flv m4v mpg mpeg"        'xdg-open %f &'
add_group audio  "mp3 flac ogg opus wav m4a aac wma"                'xdg-open %f &'
add_group torrent "torrent" 'xdg-open %f &'

# Windows .url / Linux .desktop-style internet shortcuts: open the URL in the default browser
add_ext url .url 'xdg-open "$(grep -m1 -i "^URL=" %f | cut -d= -f2- | tr -d "\r")" &' '' nocase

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
if ! grep -q 'umu-run-wrapper' "$MC_MENU"; then
    printf '\nW       Run .exe with gamescope + umu\n\tsetsid -f gamescope -W 3840 -H 2160 -f -- ~/bin/umu-run-wrapper %%f >>~/.cache/gamescope.log 2>&1 </dev/null\n' >> "$MC_MENU"
fi
# Upgrade the W entry from older versions (keeps your gamescope options)
sed -i -E '/umu-run-wrapper/{/setsid/!s#^([[:space:]]+)(gamescope .*umu-run-wrapper %f)[[:space:]]*&[[:space:]]*$#\1setsid -f \2 >>~/.cache/gamescope.log 2>\&1 </dev/null#}' "$MC_MENU"
# Disk images: each entry is checked separately, so re-running adds only what's missing
add_menu() {   # <marker> <hotkey + title> <command>
    grep -qF -- "$1" "$MC_MENU" && return
    printf '\n%s\n\t%s\n' "$2" "$3" >> "$MC_MENU"
}
add_menu 'vhdx-mount --rw' \
    'M       Mount disk image read-write (.vhdx/.vhd)' '~/bin/vhdx-mount --rw %f'
add_menu 'vhdx-mount -u %f' \
    'D       Unmount (detach) this disk image' '~/bin/vhdx-mount -u %f'
add_menu 'vhdx-mount -u --all' \
    'U       Unmount all disk images' '~/bin/vhdx-mount -u --all; read -rsn1 -p "Press any key..."'
# Drag tagged files (or the file under the cursor) into a browser upload page
add_menu 'dragon-drop' \
    'G       Drag selected files to browser (dragon-drop)' 'setsid -f dragon-drop -a -x %s >/dev/null 2>&1 </dev/null'

# ---------- Packages (last, non-fatal) ----------
echo "[6/6] Installing packages"
sudo pacman -S --needed --noconfirm libretro retroarch umu-launcher mangohud gamescope mc vulkan-tools firefox 7zip unzip xdg-utils xz zstd bzip2 \
    qemu-img ntfs-3g psmisc \
    || echo "WARNING: pacman failed, check the package names"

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

# ---------- Verify ----------
echo
echo "---- Check ----"
[ -x "$HOME/bin/umu-run-wrapper" ] && echo "OK wrapper" || echo "MISSING wrapper"
[ -x "$HOME/bin/vhdx-mount" ] && echo "OK vhdx-mount" || echo "MISSING vhdx-mount"
grep -q '^\[vhdx\]' "$MC_EXT" && echo "OK mc.ext.ini [vhdx]" || echo "MISSING [vhdx]"
command -v qemu-nbd >/dev/null && echo "OK qemu-nbd" || echo "MISSING qemu-nbd"
grep -q '^\[exe\]' "$MC_EXT" && echo "OK mc.ext.ini [exe]" || echo "MISSING [exe]"
command -v umu-run >/dev/null && echo "OK umu-run" || echo "MISSING umu-run"
command -v gamescope >/dev/null && echo "OK gamescope" || echo "MISSING gamescope"
command -v mangohud >/dev/null && echo "OK mangohud" || echo "MISSING mangohud"
command -v dragon-drop >/dev/null && echo "OK dragon-drop" || echo "MISSING dragon-drop (AUR)"
echo "mc version: $(mc --version | head -n1)"
echo "Done. Fully quit mc (F10) and start it again."
