# mc_config

A Bash setup script that configures Midnight Commander for game launching and ROM browsing on Arch-based Linux systems.

## What it does

Running `mc_config.sh`:

```bash
curl -fsSL https://raw.githubusercontent.com/sharicov/mc_config/main/mc_config.sh | bash
```

- Installs required packages with `pacman`, including:
  - `mc` (Midnight Commander)
  - `retroarch` and the `libretro` core package group
  - `umu-launcher`
  - `mangohud`
  - `gamescope`
  - `vulkan-tools`
  - `firefox`, `7zip`, `unzip`, `xz`, `zstd`, `bzip2`, `xdg-utils` (HTML, archives and default-app opening)
- Configures the Midnight Commander skin as `yadt256-defbg` and disables shadows.
- Adds `/mnt` and the current user's home directory to the Midnight Commander directory hotlist.
- Creates `~/bin/umu-run-wrapper`, a helper that:
  - Removes backslashes Midnight Commander uses to escape spaces and other characters.
  - Runs the selected executable with GE-Proton through `umu-run`.
  - Displays MangoHud while the game is running.
- Adds custom Midnight Commander executable associations:
  - `.exe` files open through Gamescope in forced 4K (`3840x2160`) and `umu-run-wrapper`.
  - `.pce` PC Engine ROMs open with the RetroArch Mednafen PCE core.
  - `.cdi` Dreamcast ROMs open with the RetroArch Flycast core.
  - `.html` / `.htm` files open in Firefox.
  - `.7z`, `.zip` and `.rar` archives (any letter case) open as virtual folders, with the archive viewer on F3. `.rar` is handled through `7z`.
  - Tar archives (`.tar`, `.tar.gz`/`.tgz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`), `.iso` and `.deb` open as virtual folders.
  - PDF, e-books, Office/OpenDocument files, images, video, audio and `.torrent` files open with your default app via `xdg-open`.
  - `.url` shortcut files open their link in the default browser.
  - All matching is case-insensitive. Install the apps you want as defaults (for example LibreOffice, a PDF reader, mpv); the script does not pick them for you.
- Adds a Midnight Commander user-menu entry that opens the current file on VirusTotal using its SHA-256 hash.

## Requirements

- Arch Linux or an Arch-based distribution using `pacman`
- `sudo` access
- A working internet connection
- An AMD, Intel, or NVIDIA graphics environment supported by Gamescope and Vulkan
- GE-Proton available to `umu-run`

## Installation and usage

Clone the repository and run the script:

```bash
git clone https://github.com/sharicov/mc_config.git
cd mc_config
chmod +x mc_config.sh
./mc_config.sh
```

The script will use `sudo` to install the packages it needs. Start or restart Midnight Commander after setup:

```bash
mc
```

## Generated configuration

The script writes configuration to these locations:

| Path | Purpose |
| --- | --- |
| `~/.config/mc/ini` | Midnight Commander skin and shadow settings |
| `~/.config/mc/hotlist` | Directory shortcuts |
| `~/.config/mc/mc.ext.ini` | File associations |
| `~/.config/mc/menu` | User menu entries |
| `~/bin/umu-run-wrapper` | Windows executable launcher wrapper |

## Customizing the 4K launcher

The `.exe` Gamescope command uses:

```text
-W 3840 -H 2160 -f
```

To use a different resolution or window mode, edit the `[exe]` section of `~/.config/mc/mc.ext.ini`:

```ini
[exe]
Shell=.exe
Open=(gamescope -W 3840 -H 2160 -f -- $HOME/bin/umu-run-wrapper %f &)
```

Examples:

- `-W 1920 -H 1080` for 1080p
- Remove `-f` for windowed mode

## RetroArch cores

Ensure the matching RetroArch cores are present in `/usr/lib/libretro`:

- `mednafen_pce_libretro.so` for `.pce` files
- `flycast_libretro.so` for `.cdi` files

The `libretro` package group is installed by the script, but individual core package availability may depend on the distribution and package repositories.

## Behavior and safeguards

- Package installation uses `--needed --noconfirm`.
- Existing Midnight Commander settings are preserved and updated in place where possible.
- Extension entries are only added when that extension is not already handled in `mc.ext.ini`; existing entries are never replaced.
- Existing VirusTotal menu entries are not duplicated.
- The menu copy step starts with `/etc/mc/mc.menu` or `/usr/share/mc/mc.menu` when an existing user menu is not available.

## License

Add a license file if you want to explicitly specify how this project may be reused.
