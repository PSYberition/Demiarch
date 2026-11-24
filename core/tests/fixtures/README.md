# Test fixtures

These directories are **synthetic example machines**, not dumps of real
hardware. Vendor, product, CPU model and disk serial strings are fake on
purpose (serials use `0000000000` where a serial is present). They exist
only so hardware detection and installer dry-runs can be tested without
touching a real computer.

Each folder under here is one scenario:

- `amd-desktop` — desktop, AMD CPU and two AMD GPUs, NVMe plus HDD
- `amd-laptop` — laptop, AMD GPU, touchpad and touchscreen, plus a USB stick;
  32-bit graphics drivers turned off
- `nvidia-desktop` — desktop, Intel CPU, supported NVIDIA GPU, two kernels
- `nvidia-hybrid-laptop` — laptop, Intel plus a supported NVIDIA GPU
  (`prime-run`), NVMe plus an SD card
- `nvidia-pascal-hybrid-laptop` — laptop, Intel plus an older NVIDIA GPU
  that Arch no longer supports (`DRI_PRIME=1`, AUR driver flagged)
- `nvidia-pascal-bios-desktop` — desktop started in BIOS mode (the
  installer must refuse this), older NVIDIA GPU
- `kvm-virtual-machine` — QEMU/KVM guest. The DMI vendor and product are
  the standard QEMU strings a virtual machine reports
  (`QEMU` / `Standard PC (Q35 + ICH9, 2009)`), not a host fingerprint.
  Microcode and firmware are omitted for virtual machines.

PCI vendor and device IDs in the fake `/sys` trees are public chip IDs
used to exercise driver selection (AMD, Intel, NVIDIA Turing-and-newer vs
older cards). They are not unique machine identifiers.

`expect.conf` and `install-expect.txt` describe the results the tests
require. Do not replace these trees with real `/sys` or `/proc` dumps,
and do not add real serial numbers, hostnames, or personal machine names.
