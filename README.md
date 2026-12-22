# Linux on the iPad Pro 2020 (A12Z)

Debian 13 with GNOME or KDE Plasma on an iPad Pro 11-inch, 2nd generation (2020, Apple A12Z / T8027, board J417,
`iPad8,9`). iPadOS stays installed; Linux lives in a file on the same storage and is started
tethered: every boot goes through DFU and a boot ROM exploit run from an RP2350 board.

The Wi-Fi + Cellular model (`iPad8,10`, board J418) runs too, without its modem; see
[docs/04-building.md](docs/04-building.md).

## What works

| Area | State |
|---|---|
| Display | Internal panel 2388x1668 at 120 Hz, correct colours, tear-free, backlight, rotation; variable refresh rate 24 to 120 Hz (experimental, off by default, see [docs/07-booting.md](docs/07-booting.md)) |
| Touch | Multitouch through the Apple touch controller (firmware from your own iPadOS image) |
| GPU | OpenGL ES and Vulkan through Mesa's asahi driver (G11G), GNOME on Wayland, browsers accelerated |
| Video decoding | H.264, HEVC (8/10 bit) and VP9 in hardware, used by Firefox and Chrome through VA-API |
| Wi-Fi, Bluetooth | BCM4378 (firmware from your own iPadOS image) |
| Storage | Internal NVMe; Linux root in an image file inside an APFS volume, iPadOS untouched |
| USB-C | Device (gadget) mode, host mode with USB 2 and SuperSpeed, automatic role switch |
| External display | DisplayPort alternate mode with audio, mode from EDID |
| Audio | All eight speaker amplifiers, off by default (see Safety) |
| Microphones | The five microphones through the AOP's audio firmware: one source "iPad-Mikrofon" (sum of all five, no beamforming or noise suppression) |
| Sensors | Through Apple's AOP (always-on processor) firmware, loaded by the kernel: accelerometer and gyroscope (auto-rotation), two ambient light sensors (auto-brightness), compass, barometer; SoC temperatures |
| Buttons | Side button (screen off/on, sleep), volume buttons |
| Keyboard cover | Smart Connector keyboards that speak the ID bus accessory protocol: keyboard, media keys, touchpad (multitouch, two-finger scroll and click) and keyboard backlight; hot-plug. Tested with a Logitech Combo Touch only. The cover's hall sensor is a lid switch: closing sleeps, opening wakes |
| Desktop | GNOME (default) or KDE Plasma 6 (`A12Z_DESKTOP=kde`); tablet mode follows the keyboard: on while no USB, Bluetooth or Smart Connector keyboard is attached |
| Power | CPU frequency scaling, cpuidle, battery and charging status, RTC |
| Sleep | s2idle at about 0.65 W, wake by the side button or by opening the cover; panel and display chain powered down while the screen is off, GPU powered down by its firmware when idle |

## What does not work

- Cameras, Face ID, Apple Pencil, cellular, GPS, proximity sensor.
- Apple's Magic Keyboard (it uses the Smart Connector's fast UART link; that driver path exists, is off by
  default and has never run against hardware). Other Smart Connector keyboards than the Combo Touch are
  untested.
- Power-off: `systemctl poweroff` ends in a restart (which brings iPadOS back) instead of leaving the iPad
  off, at least with USB power attached. Restart works. See [docs/07-booting.md](docs/07-booting.md).
- AV1 hardware decoding.
- Wake from sleep by touch, RTC alarm or cable.
- Occasionally a red picture after switching the screen off and on very quickly; only a reboot helps.
- The boot is tethered and the exploit does not succeed on every attempt (about 60 % per try on the author's setup).
- Deep sleep (suspend to RAM) and hibernation.

## Safety and security

Read this before you start.

- **Data loss.** Creating the Linux volume and writing the image touches the storage iPadOS uses. Back up
  the iPad first. Never modify the Linux image file from iPadOS or macOS afterwards; see
  [docs/05-storage.md](docs/05-storage.md).
- **Speakers.** The speaker driver has no speaker protection (no limiter, no feedback from the
  amplifiers' sense data). The kernel therefore keeps the speakers off unless booted with
  `snd_soc_j417.unsafe_speakers=1`. The root file system routes audio through a crossover and a
  software limiter, but loud playback may still damage the speakers. Your risk.
- **GPU driver.** The GPU kernel driver maps the firmware's memory area writable into every GPU context
  (inherited from the driver this work builds on). A malicious program that can submit shaders could take
  over the kernel. Do not run untrusted code on this system.
- **Debug access.** The initramfs offers a root shell on the USB serial gadget and the default root file
  system has a passwordless desktop user. This is a development setup, not a hardened system.
- **Exploit.** Booting uses a boot ROM exploit on your own device. Nothing is written to the boot chain;
  a restart brings iPadOS back.

## How it fits together

    RP2350 board ── boot ROM exploit in DFU ──> patched iBSS (iPadOS 18.6.2) ──> m1n1 ──> Linux
                                                        │
                    GPU and SIO firmware, signed for your device by Apple, loaded by iBoot

The images come either from a computer on every boot, or, once set up, from the board's own flash
and the iPad's NVMe ([docs/08-stick.md](docs/08-stick.md)).

| Repository | Content |
|---|---|
| this one | patch stacks, device tree, build, firmware, install and boot scripts, documentation |
| `Pauli1Go/usbliter8-t8027` | exploit firmware for the RP2350 (fork of burnegg's T8027 port of usbliter8), with the stick mode that boots without a computer |
| `Pauli1Go/HoolockLinux`, branch `a12z` | the kernel patch stack as commits, for reading (fork of HoolockLinux/linux) |
| `Pauli1Go/m1n1`, branch `a12z` | the m1n1 patch stack as commits (fork of HoolockLinux/m1n1) |
| `Pauli1Go/a12z-autodfu` | optional: firmware for an automated rig that enters DFU over USB-PD |

No Apple firmware, no extracted Apple data and nothing bound to a device is in these repositories.
The scripts download what is needed from Apple's servers to your machine.

## Getting started

Work through the documents in order.

1. [Hardware](docs/01-rig-hardware.md): an RP2350 board with a USB-A host port and two cables.
2. [Host setup](docs/02-host-setup.md): tools on the computer (the author uses macOS on Apple Silicon).
3. [Firmware](docs/03-firmware.md): download and convert the Apple files (no per-device ticket needed).
4. [Building](docs/04-building.md): kernel, m1n1, initramfs, Mesa, boot images.
5. [Storage](docs/05-storage.md): create the Linux volume and write the root file system.
6. [Root file system](docs/06-rootfs.md): build and configure Debian.
7. [Booting](docs/07-booting.md): DFU, exploit, boot, with the computer sending the images.
8. [Booting without a computer](docs/08-stick.md): kernel sets on the iPad's NVMe, the rest in the
   board's flash. Optional, and needs 1 to 7 first.

[Troubleshooting](docs/troubleshooting.md) · [Automated rig](docs/appendix-autodfu-rig.md) ·
[Firmware directory layout](docs/fw-dir-layout.md)

## How far this has been reproduced

The author's device runs exactly these kernel, m1n1 and device tree sources. The scripts in this
repository are cleaned-up versions of what was used.

- **Run again from scratch in this form:** the firmware download, the whole build (kernel, m1n1, video
  decoder firmware, initramfs, boot set, Mesa) and the root file system build. The boot set built that
  way was booted on the author's iPad and passed his regression checks; the Mesa libraries came out
  byte-identical to the ones on his device.
- **Run on the device in this form:** `scripts/boot/boot.sh` from the pwned DFU onwards (iBSS, images,
  GPU and SIO firmware as IMG4s, `bootx`). Since 2026-12-14 the kernel loads the GPU and SIO firmware
  itself and the default boot has no hold step; that was tested with the author's own boot scripts,
  not with this repository's `boot.sh` (see `STATUS-boot.md`).
- **Not run again in this form:** the storage steps (done once, by hand, with the commands the scripts
  contain), writing and booting the freshly built root file system, fetching a new ticket, and getting
  into pwned DFU with a plain board after entering DFU by hand (the author's automated rig does that
  part for him).

`STATUS-build.md`, `STATUS-boot.md` and `STATUS-install.md` say this for each step. Read them before
relying on a step.

## Credits

- [badapple](https://github.com/kieroid/badapple) by kiki: A12 support for m1n1 and Linux, the display,
  touch, GPU and audio base drivers, and the boot tooling this work starts from. Patches named `*-00xx`
  are badapple's (GPL-2.0-or-later OR MIT), see `NOTICES-badapple.md`.
- [Hoolock Linux](https://github.com/HoolockLinux): m1n1 and kernel trees for A-series devices.
- [Asahi Linux](https://asahilinux.org): m1n1, the kernel drivers, the AVD video decoder driver and
  firmware, Mesa's asahi driver, the VA-API driver.
- usbliter8 and burnegg's T8027 port: the boot ROM exploit.
- linux-apfs-rw: the APFS driver used to read the iPadOS volumes.

## AI assistance

Large parts of the code and documentation here were written with AI assistance (Claude) under the
author's direction and tested on a single device. Do not submit any of it to upstream projects that do
not accept AI-assisted contributions; m1n1 is one of them.

## Licence

Kernel patches: GPL-2.0, as the files they touch (individual files carry SPDX tags). m1n1 patches: MIT,
as m1n1. badapple patches: GPL-2.0-or-later OR MIT. Scripts and documentation of this repository: MIT.
Licence texts are in `LICENSES/`.
