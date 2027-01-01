# mc_config

A Bash setup script that configures Midnight Commander for game launching, ROM browsing and running games from **VHDX disk images**, including images stored on a NAS, on Arch-based Linux systems.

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
  - `vulkan-tools`, `xorg-xrandr` (detecting the monitor resolution for Gamescope)
  - `firefox`, `xdg-utils` (HTML and default-app opening)
  - `7zip`, `zip`, `unzip`, `xz`, `zstd`, `bzip2`, `lz4`, `lzip`, `lzop`, `cabextract`, `lhasa`, `arj`, `cpio` (archives)
  - `qemu-img` (provides `qemu-nbd`), `ntfs-3g`, `psmisc` and `rsync` (mounting and creating VHDX/VHD images)
- Installs `dragon-drop` from the AUR when `yay` or `paru` is available (otherwise it tells you to install it)
- Installs common Windows runtimes into the shared Proton prefix with winetricks (`dotnet48`, `vcrun2010`, `vcrun2012`, `vcrun2013`, `vcrun2022`, `corefonts`), once.
- Configures the Midnight Commander skin as `yadt256-defbg` and disables shadows.
- Turns on **Lynx-like motion** in the panel options: the Left arrow goes to the parent folder and Right enters a folder (when the command line is empty).
- Turns on **Compute totals** and **Verbose operation**, so copying and moving show an overall progress bar, total size, file count and ETA (not just the current file).
- Adds `/mnt`, `/mnt/vhdx` (mounted disk images), `/mnt/iso` (mounted ISO images) and the current user's home directory to the Midnight Commander directory hotlist.
- Creates `~/bin/umu-run-wrapper`, a helper that:
  - Removes backslashes Midnight Commander uses to escape spaces and other characters.
  - Runs the selected executable with GE-Proton through `umu-run`, in the one Wine prefix all games share (see [Shared prefix](#shared-prefix-and-windows-runtimes)).
  - Displays MangoHud while the game is running.
- Creates `~/bin/vhdx-mount`, a helper that mounts `.vhdx` / `.vhd` disk images and `.iso` images (see [Disk images](#disk-images-vhdx--vhd--iso)).
- Installs `~/bin/vhdx_from_folder.sh`, which packs a folder into a VHDX (see [Creating a VHDX from a folder](#creating-a-vhdx-from-a-folder)).
- Adds custom Midnight Commander executable associations:
  - `.exe` files open fullscreen in Gamescope at your monitor's resolution, through `umu-run-wrapper`.
  - `.bat` / `.cmd` batch files are started the same way (e.g. GOG's DOS games, which start DOSBox from a batch file; see [Batch files](#batch-files-bat--cmd)).
  - `.vhdx` / `.vhd` disk images and `.iso` images are mounted with `vhdx-mount` (pressing Enter again offers to unmount).
  - `.pce` PC Engine ROMs open with the RetroArch Mednafen PCE core.
  - `.cdi` Dreamcast ROMs open with the RetroArch Flycast core.
  - `.html` / `.htm` files open in Firefox.
  - `.7z`, `.zip` and `.rar` archives (any letter case) open as virtual folders, with the archive viewer on F3. `.rar` is handled through `7z`.
  - Tar archives (`.tar`, `.tar.gz`/`.tgz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`, `.tar.lz4`, `.tar.lz`, `.tar.lzma`, `.tar.lzo`, `.tar.Z`) and `.deb` open as virtual folders.
  - More archive formats open as virtual folders through 7-Zip, with F3 listing the contents: `.cab`, `.arj`, `.lzh`/`.lha`, `.cpio`, `.wim`, `.xar`, `.dmg`, `.msi`, `.chm`, `.rpm`, `.zipx`.
  - Zip-based formats open as virtual folders: `.jar`, `.war`, `.apk`, `.xpi`, `.ipa`, `.nupkg`, `.whl`.
  - Single compressed files (`.gz`, `.bz2`, `.xz`, `.zst`, `.lz4`, `.lzma`, `.lz`, `.Z`) show their decompressed content in the viewer.
  - PDF, e-books, Office/OpenDocument files, images, video, audio and `.torrent` files open with your default app via `xdg-open`.
  - `.url` shortcut files open their link in the default browser.
  - `.md` / `.markdown` files open in Midnight Commander's built-in text viewer (like F3; **F4** still edits them).
  - All matching is case-insensitive. Install the apps you want as defaults (for example LibreOffice, a PDF reader, mpv); the script does not pick them for you.
- Adds Midnight Commander user-menu entries (F2):
  - **V**: open the current file on VirusTotal using its SHA-256 hash
  - **W**: run the current `.exe` with Gamescope + umu
  - **O**: open the current disk image or ISO: mount it read-only and go into its folder
  - **M**: mount the current disk image **read-write** and go into its folder
  - **C**: create a VHDX from the folder under the cursor (only shown on folders)
  - **D**: unmount the selected disk image or ISO
  - **U**: unmount everything mounted under `/mnt/vhdx` and `/mnt/iso`, wherever the cursor is
  - **Z**: zip the selected files and folders (or the one under the cursor) into the other panel's folder (see [Zipping files](#zipping-files))
  - **X**: extract the archive under the cursor into the other panel's folder (only shown on archives; see [Extracting archives](#extracting-archives))
  - **G**: drag the selected files into a browser
  - **I**: drop files from other apps into the current folder (see [Drag and drop](#drag-and-drop))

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

The helper commands are installed in `~/bin`. The script adds `~/bin` to your command search path, for fish with `fish_add_path` and for bash in `~/.bashrc`, so commands like `umu-tricks` or `vhdx-mount` work by name in new terminals.

The script writes configuration to these locations:

| Path | Purpose |
| --- | --- |
| `~/.config/mc/ini` | Midnight Commander skin, shadows, Lynx-like motion and copy/move progress settings |
| `~/.config/mc/hotlist` | Directory shortcuts |
| `~/.config/mc/mc.ext.ini` | File associations |
| `~/.config/mc/menu` | User menu entries |
| `~/bin/umu-run-wrapper` | Windows executable launcher wrapper |
| `~/bin/umu-gamescope` | Starts a game in Gamescope at the monitor's resolution |
| `~/bin/umu-tricks` | Installs winetricks packages into the shared prefix, skipping installed ones |
| `~/.config/umu-gamescope.conf` | Optional: your own Gamescope resolution / options (you create it) |
| `~/Games/umu/umu-default/` | The Wine prefix all games share (runtimes, saves, settings) |
| `~/bin/vhdx-mount` | VHDX/VHD mount helper |
| `~/bin/mc-extract` | Extracts an archive in one go (F2 → X) |
| `~/bin/mc-drop` | Receives files dropped from other apps (F2 → I) |
| `~/bin/mc-zip` | Zips the selection into the other panel's folder (F2 → Z) |
| `~/.config/fish/conf.d/mc-follow.fish`, a block in `~/.bashrc` / `~/.zshrc` | Prompt hook that lets mc's panel follow a mounted image (only active inside mc) |
| `~/bin/vhdx_from_folder.sh` | Packs a folder into a VHDX |
| `~/.cache/vhdx-mount/` | Records of which images are mounted where |

## Batch files (.bat / .cmd)

Some games start through a Windows batch file instead of an `.exe`, most often GOG's DOS games, which ship a Windows build of DOSBox:

```bat
@start "" /B DOSBox\DOSBox.exe -noconsole -conf witchaven-base.conf -conf witchaven-game.conf
```

Press **Enter** on the `.bat` (or `.cmd`) in mc, and it starts like an `.exe`: through Gamescope, in the shared Proton prefix, with the monitor selection.

- The launcher reads the batch file and runs its program line (here `DOSBox\DOSBox.exe` with all its options) directly, from the batch file's folder. A plain `start "" /B …` would let the batch file end straight away, and Gamescope would close with it.
- `start` options are handled: the window title, `/B`, `/WAIT`, `/MIN`, and `/D <folder>` (the working directory). `REM` lines are ignored.
- Batch files without a program line (only `echo`, `copy`, …) are run with Wine's `cmd /c`.
- The command that was run is logged in `~/.cache/umu-run-wrapper.log`.

## Gamescope resolution

Pressing **Enter** on an `.exe` (or **F2 → W**) runs `~/bin/umu-gamescope`. It starts the game fullscreen in Gamescope at the resolution of the monitor you play on:

- **One monitor:** its resolution is used straight away.
- **Several monitors:** a selection window asks where to start the game:
  ```
  ┌─────── Start the game on which monitor? ────────┐
  │  ▶ HISENSE 4K             HDMI-A-1   3840x2160  │
  │    LG ULTRAWIDE           DP-1       3440x1440  │
  │    Cancel                                       │
  │                                                 │
  │  Starting on HISENSE 4K in 5 s                  │
  │  ↑↓ or mouse · Enter/click start · Esc cancel   │
  └─────────────────────────────────────────────────┘
  ```
  - The **primary** monitor is on top, then the other monitors from left to right, then **Cancel**. Primary is:
    1. the monitor set as `GAMESCOPE_PRIMARY` in `~/.config/umu-gamescope.conf`, if it's connected (see below);
    2. otherwise the monitor marked primary in the desktop's display settings (`xrandr`; Hyprland has no such setting);
    3. otherwise the **top-left** monitor of your monitor layout (position 0,0).

    The mouse position is not used.
  - Without input, the game starts on the primary monitor after **5 seconds**. Any key, or choosing with the mouse, stops the countdown.
  - **↑ / ↓** choose, **Enter** starts, **Esc** (or Cancel) doesn't start the game.
  - With the **mouse**: click a monitor to start the game there (clicking Cancel cancels). Pointing at a line highlights it, and the wheel moves the selection.
  - Monitor names are the ones the monitors report themselves (from their EDID).
  - Hyprland normally opens new windows on the monitor with the **mouse pointer**. So on **Hyprland** the launcher lets Hyprland itself start Gamescope with a window rule for the chosen monitor (`hl.dsp.exec_cmd(…, { monitor = "DP-1" })` on Hyprland 0.55+, `exec [monitor DP-1] …` on older versions), and the game opens there, wherever the mouse is. If Hyprland refuses the rule, the game starts normally with a short note. On other desktops the window opens where the pointer is, so move it to the monitor you choose.

To always use a fixed resolution (no detection, no selection window) or add Gamescope options, create `~/.config/umu-gamescope.conf`:

```bash
GAMESCOPE_SIZE=2560x1440     # fixed output resolution
GAMESCOPE_ARGS="-r 60"       # extra gamescope options, e.g. a 60 fps limit
GAMESCOPE_PRIMARY="HISENSE 4K"   # primary monitor: its name as shown in the window, or its connector (HDMI-A-1)
GAMESCOPE_HDR=0              # force HDR off (0) or on (1); normally automatic, see below
GAMESCOPE_WSI=0              # force gamescope's Vulkan layer off (0) or on (1); normally automatic
```

**gamescope's Vulkan layer (WSI) is chosen automatically per PC:**

- **NVIDIA GPU:** off (`ENABLE_GAMESCOPE_WSI=0`). With it on, games crash right after their window appears: the screen goes black and the game closes, with `launch: Primary child shut down!` in `gamescope.log`. Games still run inside Gamescope, through XWayland.
- **AMD / Intel GPU:** on, because HDR needs it.

The same setup can therefore be used on different PCs. `gamescope.log` records `(WSI=0)` or `(WSI=1)` for every start.

### HDR (automatic)

HDR is turned on automatically when both of these are true:

- the GPU allows it: AMD or Intel, where the Vulkan layer is on (not NVIDIA, see above);
- the monitor the game opens on reports HDR10 (or HLG) in its EDID, the capability data every monitor sends.

Games then start with `gamescope --hdr-enabled`, and DXVK / Proton offer HDR to the game (`DXVK_HDR=1`, `PROTON_ENABLE_HDR=1`). The launcher shows `HDR on (DP-1 supports HDR)`. On monitors without HDR, nothing changes and nothing is shown.

- Hyprland 0.55 and newer switches the monitor to HDR by itself while an HDR game is fullscreen. On older versions, or other desktops, enable HDR for the monitor in the desktop settings.
- Turn HDR on in the game's own options too, if it has them.
- To force it, put `GAMESCOPE_HDR=0` (always off) or `GAMESCOPE_HDR=1` (always on, except on NVIDIA) in `~/.config/umu-gamescope.conf`.
- The EDID check uses Python (installed with umu-launcher).

Don't set a resolution above your monitor's: the game then renders more pixels than the screen can show, which costs performance, and some games (e.g. Unreal Engine games) crash at startup.

Games start fully detached from mc (`setsid -f`), so Gamescope and umu messages don't cover the mc panels, and a game keeps running even if you quit mc. Messages are written to log files instead:

- `~/.cache/gamescope.log`: Gamescope output, including the resolution used
- `~/.cache/umu-run-wrapper.log`: umu / Proton output (check here if a game doesn't start)

To test a game without Gamescope, run it directly: `env GAMEID=umu-default PROTONPATH=GE-Proton umu-run "/path/to/Game.exe"`.

Re-running the script upgrades `.exe` entries and the **W** menu entry from older versions (fixed 4K) to this launcher.

## Disk images (VHDX / VHD / ISO)

Keep a game install packed as a single `.vhdx` file (for example one made with the VhdxFromFolder scripts) and run it straight from mc.

1. In mc, put the cursor on the `.vhdx` and press **F2 → O** (or just **Enter**).
2. A dialog box asks for your `sudo` password if needed, then shows progress and the result:
   ```
   ┌───────────── Mount image ──────────────┐
   │  My Game.vhdx                          │
   │  → /mnt/vhdx/My Game  (read-only)      │
   │                                        │
   │  Password: ******▏                     │
   │                                        │
   │  Enter confirm · Esc cancel            │
   └────────────────────────────────────────┘
   ```
   The image is mounted **read-only** at `/mnt/vhdx/<image name>`.
3. With **F2 → O** (or **F2 → M**), the panel goes straight into the mounted folder. With **Enter**, the panel stays where it is (see the note below). Jump there with the hotlist (`Ctrl+\`).
4. Press **Enter** on the game's `.exe` to start it as usual.
5. When you're done, close the game and press **F2 → D**. This works with the cursor on the `.vhdx`, anywhere inside its folder under `/mnt/vhdx` (the panel then goes back to the folder the image is in), or on `/mnt/vhdx` itself (which unmounts everything). **Enter** on the `.vhdx` again also offers to unmount it, and **F2 → U** unmounts everything.

> **Why Enter doesn't go into the folder:** mc runs file-type actions (Enter) outside its own shell, so nothing they do can move the panel. F2-menu commands run in mc's shell, and afterwards mc moves the panel to wherever that shell is. A small prompt hook installed by the setup (fish, bash or zsh; active only inside mc) takes the shell into the mounted folder, or out of it when unmounting. mc's shell support (the default, "subshell") must be on.

Read-only is the safe default. Proton keeps saves and settings in the prefix (`compatdata`), not in the game folder, and with a read-only mount there's never data waiting to be written to the image. If a game or mod really needs to write to its own folder, use **F2 → M** to mount it read-write.

### ISO images

`.iso` files (any letter case) work the same way: **F2 → O** (or **Enter**) to mount, **F2 → D** (or Enter again) to unmount.

- ISOs are mounted at `/mnt/iso/<image name>`, always **read-only**. **F2 → M** mounts them read-only too.
- UDF is tried first (common on game DVDs, supports long file names), then ISO 9660. Hybrid ISOs, such as Linux installers, work too.
- ISOs on a NAS, several ISOs at once, and protection against mounting the same ISO twice all work as for VHDX files (see below).
- **F2 → U** unmounts ISOs and disk images together. **F2 → D** on `/mnt/iso` unmounts only the ISOs.

Older versions of this setup opened ISOs as a virtual folder inside mc. Re-running the script switches existing `.iso` associations to mounting.

### Several images at once

You can mount as many images as you like; each gets its own folder under `/mnt/vhdx`. The same image is never attached twice, because two writers would corrupt it:

- Pressing Enter (or **F2 → M**) on an image that's already mounted shows where it's mounted and offers to unmount it. This also works when you open the same file under another path, e.g. through a symlink.
- If the file is already open by any `qemu-nbd` process, even one started by hand or by an older version, it's refused with a message saying where it's in use.
- To switch an image between read-only and read-write, unmount it first, then mount it the other way.
- Two *different* images with the same file name (e.g. `Game.vhdx` from two folders) both work: the second one is mounted at `/mnt/vhdx/Game (2)`.

### Images on a NAS (NFS, CIFS/SMB)

Images on network shares work too, as long as the share is **mounted in the system** (for example `/mnt/nas` via NFS or CIFS, or a GNOME/KDE share under `/run/user/…/gvfs`):

- File locking is turned off, since many network shares don't support it.
- If root can't read the file (NFS `root_squash`, gvfs/FUSE shares), the image is opened as your own user, and root only attaches the block device. Nothing needs to change on the NAS.

> Don't open the image through mc's built-in network browsing (`smb://`, `sh://`, `sftp://` panels). For those, mc copies the whole file to a temporary folder first.

A wired connection is recommended. The game reads its files over the network, so loading times depend on your NAS and link speed.

### Command line

```bash
vhdx-mount "Game.vhdx"           # mount read-only (or offer to unmount if mounted)
vhdx-mount --rw "Game.vhdx"      # mount read-write
vhdx-mount -u "Game.vhdx"        # unmount (also works with /mnt/vhdx/Game or any folder inside it)
vhdx-mount "Game.iso"            # mount an ISO (always read-only) at /mnt/iso/Game
vhdx-mount -u --all              # unmount everything under /mnt/vhdx and /mnt/iso (even if not mounted by vhdx-mount)
vhdx-mount -l                    # list mounted images
```

### How it works

`qemu-nbd` exposes the image as a block device (`/dev/nbdX`), and the NTFS partition on it is mounted with the kernel `ntfs3` driver (falling back to `ntfs-3g`), owned by your user. Games run inside umu's container, which can see `/mnt` because the wrapper sets `PRESSURE_VESSEL_FILESYSTEMS_RW=/mnt`. That's why images are mounted under `/mnt/vhdx`.

### Safety notes

- **Always unmount before disconnecting**, which `vhdx-mount -u` does for you. Never `kill` a `qemu-nbd` process, and never pull the plug on an image mounted read-write. Interrupting it can leave the kernel's nbd device hung until the next reboot.
- Unmounting from inside the image's folder (**F2 → D** or **F2 → U** in mc) works: if mc itself is the only thing using the folder, the image is unmounted right away, the panel moves out, and the disk is detached in the background as soon as mc has left. The image is still never detached while a file system on it is in use.
- If the dialog says the image is *still in use (by …)*, it names what is using it (the game, or another terminal inside `/mnt/vhdx/...`). Close that and try again.
- To skip the password prompt, you can allow passwordless `sudo` for `qemu-nbd`, `mount`, `umount`, `losetup`, `modprobe` and `ntfs-3g` in a sudoers drop-in. That's optional and up to you.

## Zipping files

**F2 → Z** zips the selected files and folders into the **other panel's** folder. Select several with **Insert** (or `+`); with nothing selected, it zips the file or folder under the cursor.

- The name is suggested and can be edited before it starts: `<name>.zip` for one item (a file loses its extension, `Game.iso` → `Game.zip`), or `<current folder>.zip` for several.
- Folders are zipped with everything in them, keeping their names inside the zip.
- An existing zip is never overwritten without asking.
- Uses `7z` (progress in percent) and falls back to `zip`.
- The other panel must be a normal local folder, not the inside of an archive or a remote (`sftp://`) panel.

## Extracting archives

Pressing **Enter** on an archive (`.rar`, `.zip`, `.7z`, tar, `.cab`, `.msi`, …) opens it as a folder inside mc, which is fine for looking around or taking out a few files. For unpacking a whole archive (e.g. a game), use **F2 → X** instead:

1. Open the destination folder in the **other** panel.
2. Put the cursor on the archive and press **F2 → X**.

The whole archive is extracted in one go with `7z` (tar archives with `tar`), with a progress display. This works for every archive format listed above. Single compressed files (`.gz`, `.xz`, `.zst`, …) are decompressed into the other panel; you're asked before an existing file is overwritten. If files already exist, 7z asks what to do. For multi-part archives, use it on the first part (`.part1.rar`, `.rar` or `.001`).

Why not copy out of the archive view with F5? mc then extracts every file separately, which is very slow for big "solid" RAR archives. It can also fail with `EXTFS virtual file system: shell-init: error retrieving current directory`. That error means the folder mc was started in, or was last in, no longer exists, for example after it was renamed or an image was unmounted. Restarting mc fixes that error.

## Creating a VHDX from a folder

Put the cursor on a folder (for example a game install) and press **F2 → C**. This entry only appears when the cursor is on a folder.

- `<folder>.vhdx` is created **next to the folder**, with the folder copied inside. It's an NTFS disk sized to fit, so it works both with `vhdx-mount` here and with a double-click in Windows.
- It runs with `sudo` because it needs loop devices and mounts. The finished `.vhdx` (and its `.log`) is still owned by you.
- At startup it asks whether to run in the background. Press **n** to watch progress in mc; otherwise it continues detached, and you can follow it with `tail -f "<folder>.log"`.
- While it works, you need free space of about **twice the folder size** on that drive: a temporary image plus the final VHDX.

`vhdx_from_folder.sh` is the Linux version of the VhdxFromFolder scripts. Run `vhdx_from_folder.sh --help` for all options (custom output path, label, fixed size, …).

## Drag and drop

mc runs in a terminal, so it uses [dragon-drop](https://github.com/mwh/dragon) for drag and drop in both directions.

### Out of mc (e.g. uploading to GitHub, Seafile, cloud drives)

1. Tag the files in mc with **Insert** (or just put the cursor on one file).
2. Press **F2 → G**. A small dragon-drop window appears with the files.
3. Drag from that window onto the upload area in your browser, or into another app. The window closes after the drop.

All tagged files are dragged together, as one drop.

### Into mc (e.g. saving files from a browser or another file manager)

1. Open the destination folder in mc.
2. Press **F2 → I**. A small dragon-drop window appears.
3. Drag files onto it, from a file manager, the desktop or a browser. You can drop several at once.

- **Files and folders** are copied into the current folder. If a file with the same name exists, you're asked before it's overwritten.
- **Links and images from a browser** are downloaded. An existing file is never overwritten; the new one gets a name like `cover (1).png`.
- Close the window without dropping to cancel. mc shows a short summary afterwards.

dragon-drop works on both X11 and Wayland. It's an AUR package: the script installs it automatically if you use `yay` or `paru`; otherwise run e.g. `yay -S dragon-drop` yourself.

## Shared prefix and Windows runtimes

All games run in **one shared Wine prefix**, `~/Games/umu/umu-default`, always with GE-Proton. The Windows runtimes are installed there once, and saves that games keep "in Windows" are all in one place: `~/Games/umu/umu-default/pfx/drive_c/users/steamuser/` (usually under `Documents`, `AppData/Local` or `AppData/Roaming`).

### Windows runtimes (winetricks)

Some games won't start without .NET, the Visual C++ runtimes or the standard Windows fonts. The last setup step installs these into the shared prefix:

| Package | For |
|---|---|
| `dotnet48` | .NET Framework 4.8 (launchers, tools, some games) |
| `vcrun2005` … `vcrun2022` | Visual C++ runtimes 2005, 2008, 2010, 2012, 2013 and 2015–2022 |
| `d3dx9` | DirectX 9 helper DLLs, used by many older games |
| `d3dcompiler_47` | shader compiler some DirectX 11 games load directly |
| `openal` | audio library used by some older games |
| `corefonts` | standard Windows fonts (Arial, Times New Roman, …) |

Proton already brings DirectX 9–12 (DXVK, vkd3d-proton), game audio (FAudio), video codecs and controller support. Native Microsoft replacements for those (`dxvk`, `vkd3d`, `directx9`, `faudio`, `xinput`, `wmp`/`quartz`) usually make things worse, so they're not installed.

It uses `~/bin/umu-tricks`, which first checks winetricks' own list of what's installed in the prefix and installs **only the missing packages**. (umu itself stops with `ERROR: winetricks verb '…' is already installed` as soon as one package in a list is already there.)

- The first run can take 10–30 minutes, mostly for `dotnet48`. Later runs show `already installed: 11 package(s)` and do nothing.
- It needs a graphical session, because the installers open windows. Over SSH it's skipped; run the script again from a terminal on your desktop.
- If something fails, the rest of the setup still completes, and the missing packages are tried again next time. Output is logged in `~/.cache/umu-winetricks.log`.
- `MC_CONFIG_WINETRICKS=0 ./mc_config.sh` skips the step.

#### Installing more packages for a game

Use `umu-tricks` for packages a particular game needs. It works like winetricks, but skips what's already there:

```bash
umu-tricks physx                 # older games with PhysX effects (Mirror's Edge, Batman: Arkham)
umu-tricks xact                  # older games with missing or broken sound
umu-tricks vb6run                # installers that fail with "Cannot Import ... isskin.dll"
umu-tricks vcrun6 mfc42          # very old games and installers
umu-tricks cjkfonts              # Chinese / Japanese / Korean text shown as boxes
umu-tricks --list                # what's installed in the shared prefix
```

### Keeping the shared prefix healthy

- **Always use GE-Proton with this prefix.** The launcher does this for you. When you run `umu-run` by hand, set it too: `PROTONPATH=GE-Proton umu-run …`. Without `PROTONPATH`, umu uses UMU-Proton, and switching the prefix between Proton builds can break installed runtimes, especially .NET.
- If a .NET game suddenly fails with "This application could not be started" (a Microsoft page opens), rebuild the prefix and keep your saves:
  ```bash
  mv ~/Games/umu/umu-default ~/Games/umu/umu-default.old
  ./mc_config.sh
  cp -a ~/Games/umu/umu-default.old/pfx/drive_c/users/steamuser/. ~/Games/umu/umu-default/pfx/drive_c/users/steamuser/
  ```

## RetroArch cores

Ensure the matching RetroArch cores are present in `/usr/lib/libretro`:

- `mednafen_pce_libretro.so` for `.pce` files
- `flycast_libretro.so` for `.cdi` files

The `libretro` package group is installed by the script, but individual core package availability may depend on the distribution and package repositories.

## Behavior and safeguards

- Only packages that aren't installed yet are passed to `pacman` (with `--needed --noconfirm`), so re-running the script doesn't print a warning for every installed package. Members of the `libretro` group are checked one by one.
- Existing Midnight Commander settings are preserved and updated in place where possible.
- Extension entries are only added when that extension is not already handled in `mc.ext.ini`; existing entries are never replaced.
- Existing VirusTotal, launcher and disk-image menu entries are not duplicated.
- `~/bin/umu-run-wrapper`, `~/bin/umu-gamescope`, `~/bin/umu-tricks`, `~/bin/vhdx-mount`, `~/bin/mc-extract` and `~/bin/vhdx_from_folder.sh` are rewritten on every run, so re-running the script updates them.
- The menu copy step starts with `/etc/mc/mc.menu` or `/usr/share/mc/mc.menu` when an existing user menu is not available.

## License

Add a license file if you want to explicitly specify how this project may be reused.
