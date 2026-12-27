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
  - `vulkan-tools`
  - `firefox`, `7zip`, `unzip`, `xz`, `zstd`, `bzip2`, `xdg-utils` (HTML, archives and default-app opening)
  - `qemu-img` (provides `qemu-nbd`), `ntfs-3g`, `psmisc` and `rsync` (mounting and creating VHDX/VHD images)
- Installs `dragon-drop` from the AUR when `yay` or `paru` is available (otherwise it tells you to install it)
- Installs common Windows runtimes into the Proton prefix with winetricks (`dotnet48`, `vcrun2010`, `vcrun2012`, `vcrun2013`, `vcrun2022`, `corefonts`), once (see [Windows runtimes](#windows-runtimes-winetricks)).
- Configures the Midnight Commander skin as `yadt256-defbg` and disables shadows.
- Turns on **Lynx-like motion** in the panel options: the Left arrow goes to the parent folder and Right enters a folder (when the command line is empty).
- Turns on **Compute totals** and **Verbose operation**, so copying and moving show an overall progress bar, total size, file count and ETA (not just the current file).
- Adds `/mnt`, `/mnt/vhdx` (mounted disk images), `/mnt/iso` (mounted ISO images) and the current user's home directory to the Midnight Commander directory hotlist.
- Creates `~/bin/umu-run-wrapper`, a helper that:
  - Removes backslashes Midnight Commander uses to escape spaces and other characters.
  - Runs the selected executable with GE-Proton through `umu-run`.
  - Displays MangoHud while the game is running.
- Creates `~/bin/vhdx-mount`, a helper that mounts `.vhdx` / `.vhd` disk images and `.iso` images (see [Disk images](#disk-images-vhdx--vhd--iso)).
- Installs `~/bin/vhdx_from_folder.sh`, which packs a folder into a VHDX (see [Creating a VHDX from a folder](#creating-a-vhdx-from-a-folder)).
- Adds custom Midnight Commander executable associations:
  - `.exe` files open through Gamescope in forced 4K (`3840x2160`) and `umu-run-wrapper`.
  - `.vhdx` / `.vhd` disk images and `.iso` images are mounted with `vhdx-mount` (pressing Enter again offers to unmount).
  - `.pce` PC Engine ROMs open with the RetroArch Mednafen PCE core.
  - `.cdi` Dreamcast ROMs open with the RetroArch Flycast core.
  - `.html` / `.htm` files open in Firefox.
  - `.7z`, `.zip` and `.rar` archives (any letter case) open as virtual folders, with the archive viewer on F3. `.rar` is handled through `7z`.
  - Tar archives (`.tar`, `.tar.gz`/`.tgz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`) and `.deb` open as virtual folders.
  - PDF, e-books, Office/OpenDocument files, images, video, audio and `.torrent` files open with your default app via `xdg-open`.
  - `.url` shortcut files open their link in the default browser.
  - `.md` / `.markdown` files open in Midnight Commander's built-in text viewer (like F3; **F4** still edits them).
  - All matching is case-insensitive. Install the apps you want as defaults (for example LibreOffice, a PDF reader, mpv); the script does not pick them for you.
- Adds Midnight Commander user-menu entries (F2):
  - **V**: open the current file on VirusTotal using its SHA-256 hash
  - **W**: run the current `.exe` with Gamescope + umu
  - **M**: mount the current disk image **read-write**
  - **C**: create a VHDX from the folder under the cursor (only shown on folders)
  - **D**: unmount the selected disk image or ISO
  - **U**: unmount everything mounted under `/mnt/vhdx` and `/mnt/iso`, wherever the cursor is
  - **X**: extract the archive under the cursor into the other panel's folder (only shown on archives; see [Extracting archives](#extracting-archives))
  - **G**: drag the selected files into a browser (see [Uploading files from mc](#uploading-files-from-mc))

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
| `~/.config/mc/ini` | Midnight Commander skin, shadows, Lynx-like motion and copy/move progress settings |
| `~/.config/mc/hotlist` | Directory shortcuts |
| `~/.config/mc/mc.ext.ini` | File associations |
| `~/.config/mc/menu` | User menu entries |
| `~/bin/umu-run-wrapper` | Windows executable launcher wrapper |
| `~/bin/vhdx-mount` | VHDX/VHD mount helper |
| `~/bin/mc-extract` | Extracts an archive in one go (F2 → X) |
| `~/bin/vhdx_from_folder.sh` | Packs a folder into a VHDX |
| `~/.cache/vhdx-mount/` | Records of which images are mounted where |

## Customizing the 4K launcher

The `.exe` Gamescope command uses:

```text
-W 3840 -H 2160 -f
```

To use a different resolution or window mode, edit the `[exe]` section of `~/.config/mc/mc.ext.ini`:

```ini
[exe]
Shell=.exe
Open=setsid -f gamescope -W 3840 -H 2160 -f -- ~/bin/umu-run-wrapper %f >>~/.cache/gamescope.log 2>&1 </dev/null
```

`setsid -f` starts the game fully detached from mc, so Gamescope and umu messages don't cover the mc panels, and the game keeps running even if you quit mc. Messages are written to log files instead:

- `~/.cache/gamescope.log`: Gamescope output
- `~/.cache/umu-run-wrapper.log`: umu / Proton output (check here if a game doesn't start)

Re-running the script upgrades an `[exe]` entry and **W** menu entry from older versions to this form, keeping your resolution options.

Examples:

- `-W 1920 -H 1080` for 1080p
- Remove `-f` for windowed mode

## Disk images (VHDX / VHD / ISO)

Keep a game install packed as a single `.vhdx` file (for example one made with the VhdxFromFolder scripts) and run it straight from mc.

1. In mc, select the `.vhdx` and press **Enter**. Enter your `sudo` password if asked.
2. The image is mounted **read-only** at `/mnt/vhdx/<image name>`. Jump there with the hotlist (`Ctrl+\`).
3. Press **Enter** on the game's `.exe` to start it as usual.
4. When you're done, close the game, then press **Enter** on the `.vhdx` again and answer **y** to unmount. You can also use **F2 → D** with the cursor on the `.vhdx`, on its folder under `/mnt/vhdx`, or on `/mnt/vhdx` itself (which unmounts everything), or use **F2 → U** to unmount everything.

Read-only is the safe default. Proton keeps saves and settings in the prefix (`compatdata`), not in the game folder, and with a read-only mount there's never data waiting to be written to the image. If a game or mod really needs to write to its own folder, use **F2 → M** to mount it read-write.

### ISO images

`.iso` files (any letter case) work the same way: press **Enter** to mount, Enter again (or **F2 → D**) to unmount.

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
- If unmounting says the image is *still in use*, close the game, and any terminal or mc panel that's inside `/mnt/vhdx/...` or `/mnt/iso/...`, then try again.
- To skip the password prompt, you can allow passwordless `sudo` for `qemu-nbd`, `mount`, `umount`, `losetup`, `modprobe` and `ntfs-3g` in a sudoers drop-in. That's optional and up to you.

## Extracting archives

Pressing **Enter** on a `.rar`, `.zip`, `.7z` or tar archive opens it as a folder inside mc, which is fine for looking around or taking out a few files. For unpacking a whole archive (e.g. a game), use **F2 → X** instead:

1. Open the destination folder in the **other** panel.
2. Put the cursor on the archive and press **F2 → X**.

The whole archive is extracted in one go with `7z` (tar archives with `tar`), with a progress display. If files already exist, 7z asks what to do. For multi-part archives, use it on the first part (`.part1.rar`, `.rar` or `.001`).

Why not copy out of the archive view with F5? mc then extracts every file separately, which is very slow for big "solid" RAR archives. It can also fail with `EXTFS virtual file system: shell-init: error retrieving current directory`. That error means the folder mc was started in, or was last in, no longer exists, for example after it was renamed or an image was unmounted. Restarting mc fixes that error.

## Creating a VHDX from a folder

Put the cursor on a folder (for example a game install) and press **F2 → C**. This entry only appears when the cursor is on a folder.

- `<folder>.vhdx` is created **next to the folder**, with the folder copied inside. It's an NTFS disk sized to fit, so it works both with `vhdx-mount` here and with a double-click in Windows.
- It runs with `sudo` because it needs loop devices and mounts. The finished `.vhdx` (and its `.log`) is still owned by you.
- At startup it asks whether to run in the background. Press **n** to watch progress in mc; otherwise it continues detached, and you can follow it with `tail -f "<folder>.log"`.
- While it works, you need free space of about **twice the folder size** on that drive: a temporary image plus the final VHDX.

`vhdx_from_folder.sh` is the Linux version of the VhdxFromFolder scripts. Run `vhdx_from_folder.sh --help` for all options (custom output path, label, fixed size, …).

## Uploading files from mc

Web upload pages (GitHub, Seafile, cloud drives, …) expect you to drag files in from a file manager. mc runs in a terminal, so it uses [dragon-drop](https://github.com/mwh/dragon) for this:

1. Tag the files in mc with **Insert** (or just put the cursor on one file).
2. Press **F2 → G**. A small dragon-drop window appears with the files.
3. Drag from that window onto the upload area in your browser. The window closes after the drop.

All tagged files are dragged together, as one drop. dragon-drop works on both X11 and Wayland. It's an AUR package: the script installs it automatically if you use `yay` or `paru`; otherwise run e.g. `yay -S dragon-drop` yourself.

## Windows runtimes (winetricks)

Some games won't start without .NET, the Visual C++ runtimes or the standard Windows fonts. The last setup step installs them into the Proton prefix that the `.exe` launcher uses (umu's default prefix, `~/Games/umu/umu-default`):

```bash
env GAMEID=umu-default PROTONPATH=GE-Proton umu-run winetricks -q dotnet48 vcrun2010 vcrun2012 vcrun2013 vcrun2022 corefonts
```

- It runs **once**. The first time can take 10–30 minutes, mostly for `dotnet48`. After that, later runs show `already installed`. If you change the list in the script, it runs again.
- It needs a graphical session, because the installers open windows. Over SSH it's skipped with a note; run the script again from a terminal on your desktop.
- If it fails, the rest of the setup still completes and it's tried again next time. Output is logged in `~/.cache/umu-winetricks.log`.
- `MC_CONFIG_WINETRICKS=1 ./mc_config.sh` forces a re-run, and `MC_CONFIG_WINETRICKS=0 ./mc_config.sh` skips the step.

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
- `~/bin/umu-run-wrapper`, `~/bin/vhdx-mount`, `~/bin/mc-extract` and `~/bin/vhdx_from_folder.sh` are rewritten on every run, so re-running the script updates them.
- The menu copy step starts with `/etc/mc/mc.menu` or `/usr/share/mc/mc.menu` when an existing user menu is not available.

## License

Add a license file if you want to explicitly specify how this project may be reused.
