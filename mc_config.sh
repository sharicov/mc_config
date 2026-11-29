#!/bin/bash
set -euo pipefail

# ---------- Packages ----------
# "libretro" is a pacman group containing all the cores
sudo pacman -S --needed --noconfirm libretro retroarch umu-launcher mangohud gamescope mc vulkan-tools

MC_DIR="$HOME/.config/mc"
mkdir -p "$MC_DIR" "$HOME/bin"

# ---------- Midnight Commander: skin + no shadows ----------
MC_INI="$MC_DIR/ini"
[ -f "$MC_INI" ] || printf '[Midnight-Commander]\n' > "$MC_INI"

set_mc_opt() {  # set_mc_opt key value
    if grep -q "^$1=" "$MC_INI"; then
        sed -i "s|^$1=.*|$1=$2|" "$MC_INI"
    else
        sed -i "/^\[Midnight-Commander\]/a $1=$2" "$MC_INI"
    fi
}
set_mc_opt skin yadt256-defbg
set_mc_opt shadows false

# ---------- Midnight Commander: directory hotlist ----------
HOTLIST="$MC_DIR/hotlist"
touch "$HOTLIST"
grep -q 'URL "/mnt"' "$HOTLIST" || echo 'ENTRY "/mnt" URL "/mnt"' >> "$HOTLIST"
grep -q "URL \"$HOME\"" "$HOTLIST" || echo "ENTRY \"~\" URL \"$HOME\"" >> "$HOTLIST"

# ---------- umu-run wrapper ----------
cat > "$HOME/bin/umu-run-wrapper" << 'EOF'
#!/bin/bash
# mc escapes spaces etc. with backslashes; strip them
CLEAN_PATH=$(echo "$1" | sed 's/\\//g')

PROTONPATH=GE-Proton mangohud umu-run "$CLEAN_PATH"
EOF
chmod +x "$HOME/bin/umu-run-wrapper"

# ---------- Midnight Commander: extension file ----------
MC_EXT="$MC_DIR/mc.ext.ini"
if [ ! -f "$MC_EXT" ] || ! grep -q '^\[exe\]' "$MC_EXT"; then
    [ -f "$MC_EXT" ] || printf '[mc.ext.ini]\nVersion=4.0\n\n' > "$MC_EXT"
    cat >> "$MC_EXT" << 'EOF'

# Windows games: gamescope forced to 4K (change -W/-H for other resolutions)
[exe]
Shell=.exe
Open=(gamescope -W 3840 -H 2160 -f -- $HOME/bin/umu-run-wrapper %f &)

# PC Engine ROMs
[pce]
Shell=.pce
Open=retroarch -L /usr/lib/libretro/mednafen_pce_libretro.so %f &

# Dreamcast ROMs
[cdi]
Shell=.cdi
Open=retroarch -L /usr/lib/libretro/flycast_libretro.so %p &
EOF
fi

# ---------- Midnight Commander: user menu (VirusTotal) ----------
MC_MENU="$MC_DIR/menu"
# Start from the system menu so the default entries aren't lost
if [ ! -f "$MC_MENU" ]; then
    for f in /etc/mc/mc.menu /usr/share/mc/mc.menu; do
        [ -f "$f" ] && cp "$f" "$MC_MENU" && break
    done
    touch "$MC_MENU"
fi
if ! grep -q 'virustotal.com' "$MC_MENU"; then
    printf '\nV       Open current file on VirusTotal\n\txdg-open "https://www.virustotal.com/gui/file/$(sha256sum %%f | cut -d" " -f1)" &\n' >> "$MC_MENU"
fi
