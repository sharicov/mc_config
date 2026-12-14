#!/bin/bash
# No "set -e": one failing step must not skip the rest

MC_CONF="$HOME/.config/mc"
MC_DATA="$HOME/.local/share/mc"
mkdir -p "$MC_CONF" "$MC_DATA" "$HOME/bin" "$HOME/.cache"

# ---------- umu-run wrapper ----------
echo "[1/5] Creating umu-run wrapper"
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

# ---------- mc: skin + shadows ----------
echo "[2/5] mc skin and shadows"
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
echo "[3/5] mc hotlist"
for HOTLIST in "$MC_DATA/hotlist" "$MC_CONF/hotlist"; do
    touch "$HOTLIST"
    grep -q 'URL "/mnt"' "$HOTLIST" || echo 'ENTRY "/mnt" URL "/mnt"' >> "$HOTLIST"
    grep -qF "URL \"$HOME\"" "$HOTLIST" || echo "ENTRY \"~\" URL \"$HOME\"" >> "$HOTLIST"
done

# ---------- mc: extension file (add only what's missing) ----------
echo "[4/5] mc extension file"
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
add_ext exe         .exe  '(gamescope -W 3840 -H 2160 -f -- ~/bin/umu-run-wrapper %f &)' '' nocase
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

# ---------- mc: user menu (VirusTotal + fallback launcher) ----------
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
    printf '\nW       Run .exe with gamescope + umu\n\tgamescope -W 3840 -H 2160 -f -- ~/bin/umu-run-wrapper %%f &\n' >> "$MC_MENU"
fi

# ---------- Packages (last, non-fatal) ----------
echo "[5/5] Installing packages"
sudo pacman -S --needed --noconfirm libretro retroarch umu-launcher mangohud gamescope mc vulkan-tools firefox 7zip unzip xdg-utils xz zstd bzip2 \
    || echo "WARNING: pacman failed, check the package names"

# ---------- Verify ----------
echo
echo "---- Check ----"
[ -x "$HOME/bin/umu-run-wrapper" ] && echo "OK wrapper" || echo "MISSING wrapper"
grep -q '^\[exe\]' "$MC_EXT" && echo "OK mc.ext.ini [exe]" || echo "MISSING [exe]"
command -v umu-run >/dev/null && echo "OK umu-run" || echo "MISSING umu-run"
command -v gamescope >/dev/null && echo "OK gamescope" || echo "MISSING gamescope"
command -v mangohud >/dev/null && echo "OK mangohud" || echo "MISSING mangohud"
echo "mc version: $(mc --version | head -n1)"
echo "Done. Fully quit mc (F10) and start it again."
