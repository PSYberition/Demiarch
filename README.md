# Demiarch

Demiarch is a universal Arch Linux installer and toolbox. Boot the official
Arch ISO, run one script, and end up with a base
system and, if you want it, a tiling Hyprland desktop.

Hardware is detected, not listed: the same install chooses CPU microcode and
graphics drivers for NVIDIA, AMD Radeon or Intel, including laptops with two
GPUs. Packages are installed from small modules first, and fall back to
pacman or the AUR when no module exists.

> **Warning: this always erases every disk you choose, completely.** Demiarch
> does not dual-boot, does not keep or reuse old partitions, and does not
> install next to another system. Back up anything you want to keep first.
> A real install only runs from the Arch ISO, shows the disks it will wipe,
> and waits for you to type `erase`. If an install stops partway, running it
> again starts over and wipes those disks again after a new confirmation.

This project is early (first release `v0.1.0`; the toolbox reports
`0.0.0-dev`). Expect rough edges, and always read the `--dry-run` plan on
your own machine before a real install.

## Requirements

- The official Arch ISO, booted in **UEFI** mode. BIOS/CSM is refused.
- A network connection on the ISO (to install packages).
- One or more whole disks you are willing to erase completely.

## Install

On the Arch ISO, read the plan first (this changes nothing):

```
curl -fsSL https://raw.githubusercontent.com/PSYberition/Demiarch/main/install.sh \
  | bash -s -- --dry-run
```

Then install. It opens a guided, full-screen installer (arrow keys and Enter, Esc to go back) that asks a few plain-English questions, shows a review page, and only erases the drive after you confirm:

```
curl -fsSL https://raw.githubusercontent.com/PSYberition/Demiarch/main/install.sh | bash
```

The `install.sh` at the top of the repo is only a bootstrap. It downloads
a pinned release tarball of this repo from GitHub, checks it against the
SHA-256 written in the script, unpacks it to a temporary directory and runs
`core/install.sh` from it with the same options. Like the installer, it
refuses to start a real install anywhere but the Arch ISO. Read it before
piping it to bash if you like; it is short.

From a copy of the repo (for example `git clone`), run the installer
directly instead:

```
bash core/install.sh --dry-run
bash core/install.sh            # guided installer
bash core/install.sh --plain    # classic text questions (also --no-tui)
```

`--dry-run` is the only mode that also runs outside the ISO. It reads the
machine and prints the drives it would erase, the partitions, the
filesystem, the packages, the desktop and the hardware file, then stops
before the `erase` question.

The installer checks the basics (UEFI, network, clock), detects hardware,
and asks for the drive or drives, the layout if you picked more than one,
a username, a hostname, and whether to install the tiling desktop. It then:

- wipes and partitions the chosen disks (a 1 GiB EFI system partition on
  the first disk, the rest as btrfs with snapshot-ready subvolumes)
- installs the base system with `pacstrap`, including microcode and
  graphics drivers for the detected hardware, and 32-bit drivers from
  multilib (on by default, for Steam and Wine)
- sets up Limine and zram swap
- writes `/etc/demiarch/hardware.conf` and copies the toolbox into the new
  system
- unless you declined the desktop, runs `demiarch install` inside the new
  system for the small default set and the native Hyprland profile

The first boot goes to a TUI login screen (ly), styled to match the Tokyo Night
desktop, and that login starts Hyprland.
The root account is locked; the user you created can use sudo.

Unattended installs can preset every answer with environment variables, for
example:

```
DEMIARCH_DISKS="/dev/nvme0n1" \
DEMIARCH_HOSTNAME=pc DEMIARCH_USER=me DEMIARCH_PASSWORD=secret \
DEMIARCH_YES=yes bash core/install.sh
```

The same variables work through the bootstrap, since it passes its
environment on. Useful variables (see `core/install.sh --help` for the
rest):

- `DEMIARCH_DISKS` — space-separated whole disks; the first also holds `/boot`
- `DEMIARCH_LAYOUT` — `single` (default), `raid0`, or `raid1` when there are
  several disks
- `DEMIARCH_PROFILE` — `native` (tiling Hyprland, the default) or `none`
  (base system only)
- `DEMIARCH_YES=yes` — skip the typed `erase` confirmation (this wipes disks)
- `DEMIARCH_LIB32_DRIVERS=no` — leave out 32-bit graphics drivers and
  multilib
- `DEMIARCH_TIMEZONE`, `DEMIARCH_LOCALE`, `DEMIARCH_KEYMAP`

There is no disk encryption yet. `demiarch setup` is still a stub;
`core/install.sh` does that job today.

## After install

`demiarch` is on the path. Run it with no arguments for a menu, or call a
tool directly. `demiarch help` lists the tools that can run on an installed
system.

Built:

- `demiarch install` — install packages and applications on a running
  system. A name is a module when `core/packages/<name>.conf` exists (the
  file says where the package comes from, which services to enable, which
  files to link, and any setup). A name with no module is installed from
  the official repositories, or from the AUR when it is not in them.
  `--profile native` installs the default desktop set. `--list` shows
  modules, `--dry-run` prints a plan, and running it again skips packages
  that are already installed. `--yes` answers yes for official packages
  only; AUR packages are still asked about unless you pass `--yes-aur`.
  It refuses to run on the ISO, where installed packages would be lost on
  reboot.
- `demiarch hardware` — detect the machine and print a summary. `--write`
  writes `hardware.conf` (`/etc/demiarch/hardware.conf` as root on an
  installed system, otherwise `./hardware.conf`). `--dry-run` shows the
  file and where it would go. Needs no root except to write under `/etc`.

Not built yet (each tool exists and says so): `demiarch setup`,
`demiarch converge`, `demiarch drift`, `demiarch update`, and
`demiarch rollback`.

Optional personal overrides live in `/etc/demiarch/local.conf`.
`LIB32_DRIVERS="no"` there leaves out the 32-bit graphics drivers.

## Hardware detection

`core/lib/hardware.sh` reads `/sys` and `/proc` (plus installed kernels,
`/boot/limine.conf` and `local.conf`). It needs no root and works the same
on the ISO and on an installed system. `lspci` and `lsblk` add detail when
they are present.

It records laptop or desktop, CPU vendor and microcode, every GPU and which
one shows the boot screen, hybrid laptops, UEFI or BIOS, drives, memory,
Wi-Fi, Ethernet, Bluetooth, touchpad, touchscreen, and connected monitors
(best effort). Virtual machines get no microcode or firmware.

Drivers:

- `mesa` always. AMD adds `vulkan-radeon`. Intel adds `vulkan-intel` and
  `intel-media-driver`.
- NVIDIA from Turing (GTX 16xx, RTX 20xx) on gets `nvidia-open` for the
  stock kernel, or `nvidia-open-dkms` plus headers when other kernels are
  installed, with `nvidia-utils`, `egl-wayland` and `libva-nvidia-driver`.
  Hybrid laptops add `nvidia-prime` (`prime-run`).
- Older NVIDIA cards are no longer supported by Arch's driver. They are
  flagged (`NVIDIA_SUPPORTED="no"`) and noted for `nvidia-580xx-dkms` from
  the AUR (`GPU_AUR`). Nothing builds that package yet, so the open nouveau
  driver in mesa runs the card until you build it by hand. On a hybrid
  laptop the integrated GPU runs the screen, and programs can use the
  NVIDIA GPU with `DRI_PRIME=1`. `nvidia-prime` is not installed for these
  cards.
- 32-bit drivers follow the GPUs found and are on by default
  (`lib32-mesa`, plus `lib32-vulkan-radeon`, `lib32-vulkan-intel` or
  `lib32-nvidia-utils`). The installer turns on the multilib repository
  in the new system's `pacman.conf` when they are included.

On an NVIDIA desktop that drives the screens, the Hyprland machine layer
and `/etc/demiarch/session.env` get `LIBVA_DRIVER_NAME=nvidia` and
`__GLX_VENDOR_LIBRARY_NAME=nvidia`, and `nvidia_drm modeset=1` is set when
nothing else has already asked for it. A virtual machine gets
`LIBGL_ALWAYS_SOFTWARE=1` so Hyprland can draw without a real GPU.

## Desktop

The only profile that exists today is **Native Hyprland**: tiled windows,
workspaces and keyboard-driven control, in `core/desktops/native/`. It
ships HyprPanel, a Windows-like bar with a start menu, tray, quick settings
and notifications (Super+B hides or shows it; create `~/.config/hypr/bar.hide`
to start with the bar hidden), a terminal, a file manager, a launcher, a
lock screen and fonts that cover emoji, Latin, CJK and symbols. There are
no Hyprland plugins. The bar (`ags-hyprpanel-git`) is built from the AUR
during the first install of the tiling desktop, which takes a few extra
minutes. The login screen is ly, a TUI greeter on tty2 with a Tokyo Night colormix theme.

Look, feel, apps and a generated machine layer (`~/.config/hypr/machine.lua`)
are separate files. The machine layer is written from detected hardware and
is not committed.

A "familiar" (windows-like) Hyprland profile is not built. The installer
offers the tiling desktop or no desktop.

## Tests

The quick tests run from anywhere, need no root, and never touch a disk:

```
core/tests/run-hardware-tests.sh
core/tests/run-install-plan-tests.sh
core/tests/run-desktop-tests.sh
core/tests/run-bootstrap-tests.sh
shellcheck -x install.sh core/install.sh core/bin/demiarch core/lib/*.sh \
  core/tools/* core/tests/*.sh core/desktops/native/*.sh
```

The install plan and bootstrap tests check language names against
`/etc/locale.gen`, so they expect an Arch system (or one with that file).

`run-bootstrap-tests.sh` packs the working tree into a local tarball and
points the bootstrap at it with two test-only variables,
`DEMIARCH_TARBALL_URL` (for example `file:///tmp/demiarch.tar.gz`) and
`DEMIARCH_TARBALL_SHA256`. `DEMIARCH_ALLOW_UNVERIFIED=1` skips the checksum,
and only for a dry run. None of these are needed for a normal install.

They use synthetic example machines under `core/tests/fixtures/` (see that
folder's README), not dumps of real hardware. Give fixture names to run
only those.

`core/tests/run-vm-install.sh` is separate and slow. It downloads the
current Arch ISO if needed, boots it under QEMU with UEFI (edk2-ovmf), does
an unattended install onto a blank virtual disk, then boots the result and
checks for the login screen and Hyprland. It needs qemu, edk2-ovmf and a
network connection, and it is not part of the quick run above. See the top
of the script for its settings (work directory, firmware paths).

## Layout

```
install.sh    bootstrap: downloads a pinned release and runs core/install.sh
LICENSE       0BSD
CONTRIBUTING.md
RELEASING.md  how a release is tagged and pinned in the bootstrap
core/
  install.sh  base installer (needs the rest of core/)
  VERSION     toolbox version
  bin/        demiarch, the command users run
  lib/        shared helpers, including hardware detection
  tools/      one script per tool
  packages/   one .conf module per optional package
  desktops/   native/, the tiling Hyprland profile
  tests/      quick tests, an optional VM install, and fixtures/
```

Per-machine files are generated on the machine and are not committed.
`.gitignore` ignores a stray `hardware.conf` or `local.conf` at the repo
root.

## License

[0BSD](LICENSE)
