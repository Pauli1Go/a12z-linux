# 6. Root file system: Debian 13 "trixie" with GNOME or KDE Plasma

This step builds the ext4 image that [05-storage.md](05-storage.md) writes into the iPad, and
configures it so that it ends up like the author's running system.

**Honest state:** the author built his root once with an earlier version of `build-rootfs.sh`
and then configured everything **by hand on the device** over two weeks. The scripts here
reproduce that: `build-rootfs.sh` is the author's script with a variable user name and the
device's package list, and `configure.sh` performs the manual steps, with files taken from a
snapshot of the running iPad (2026-12-12). The scripts have been run from scratch once and
produced an image with the device's package set, but **that image has not been written to a
device or booted.** See `STATUS-install.md` for which step is which.

## 6.1 Requirements

- An **arm64** machine with Docker (the author: Docker Desktop on an Apple silicon Mac). The build
  runs `debian:trixie` in a privileged container and uses `chroot`; on an x86 host it would need
  qemu-user emulation, which was never tried.
- Network access from the container (Debian mirror, GitHub, extensions.gnome.org).
- Optional inputs in `rootfs/inputs/` (or `A12Z_INPUTS=<dir>`), all of which you produce yourself:

| File | From | Without it |
|---|---|---|
| `mesa-g11.tar.gz` | the Mesa build of this repository, `out/mesa/mesa-g11.tar.gz` (contains `opt/mesa-g11`) | GNOME runs on Debian's Mesa, i.e. software rendering |
| `j417-mtfw.bin` | `scripts/fetch-firmware.sh` (`$FW_DIR/apple/j417-mtfw.bin`) | touch does not come back after sleep (the initramfs copy covers normal boots) |
| `iosfw/wifi-4378b1/` | your iPad's own iPadOS system volume, `System/Library/DriverExtensions/com.apple.DriverKit-AppleBCMWLAN.dext/Firmware/C-4378__s-B1/` (files `mulana.trx`, `mulana.clmb`, `mulana.txcb`, `P-mulana_M-*_V-*__m-*.txt`) | no Wi-Fi |
| `iosfw/bt/` | same volume, `usr/share/firmware/bluetooth/BCM4378B1_*_PCIE_MulanA_*` | no Bluetooth |
| `adaptive-brightness@dmy3k.github.io.v34.zip` | the GNOME extension | downloaded from extensions.gnome.org |

The author got the Wi-Fi/BT files by mounting the iPadOS system volume read-only from Linux
(`losetup -r` on `nvme0n1p1`, then `mount -t apfs -o ro,vol=0`; the exact command lines were not
recorded). These files are Apple's and are not distributed here.

## 6.2 Build

```sh
cd rootfs
A12Z_USER=yourname ./build-rootfs.sh
```

Output in `rootfs/out/`: `a12z-rootfs.ext4` (label `a12z-root`), `packages.txt` (every installed
package with its version), `SHA256SUMS`.

| Variable | Default | |
|---|---|---|
| `A12Z_USER` | `user` | desktop user |
| `A12Z_DESKTOP` | `gnome` | `kde`: KDE Plasma 6 next to GNOME, logged in through sddm ([6.8](#68-kde-plasma)) |
| `A12Z_HOSTNAME` | `a12z` | |
| `A12Z_TZ` | `Etc/UTC` | the author uses `Europe/Vienna` |
| `A12Z_LOCALES` | `en_US.UTF-8` | first one becomes `LANG` |
| `A12Z_XKBLAYOUT` | `us` | the author uses `at` (console layout; the author's GNOME input source was also `at`) |
| `A12Z_WLAN_MODULE` | `mulana` | `mulanb` on the Wi-Fi + Cellular model (iPad8,10); then the input files are named `mulanb*` and `*_MulanB_*` |
| `SIZE` | `9G` | ext4 size while building |
| `SHRINK_TO` | `4G` | shrunk size that is copied to the iPad; empty disables. The image of the from-scratch run used 2.9 GB; raise this if `resize2fs` refuses |
| `CONFIGURE` | `1` | `0` skips `configure.sh` (gives the plain root the author started from) |
| `A12Z_INPUTS` | `rootfs/inputs` | see above |
| `DOCKER` | `docker` | |

What `build-rootfs.sh` does (as the author's script):

- `mmdebstrap --variant=important --components=main,non-free-firmware --include=<packages.txt> trixie`.
- Host name, `/etc/hosts`, time zone, locales, keyboard layout.
- `/etc/fstab` **without** an entry for `/` (the initramfs mounts `/dev/dm-0`), and
  `a12z-growfs.service` (one `resize2fs` on the first boot).
- User `A12Z_USER` in the groups `sudo,video,render,input,netdev`, **empty password**, sudo without
  password; gdm3 autologin on Wayland.
- Root autologin on the USB ACM console `ttyGS0` (drop-in for `serial-getty@ttyGS0`); root password
  locked.
- sshd with `PasswordAuthentication no`; host keys removed from the image and generated on the first
  boot by `a12z-sshkeys.service`.
- Default target `graphical.target`; `fastfetch` in the user's `.bashrc`.
- Runs `configure.sh` in the new root (below).
- `mkfs.ext4 -L a12z-root -d <root>`, then shrink to `SHRINK_TO` (`e2fsck -fy`, `resize2fs`,
  `truncate`; the author did this shrink by hand with these commands).

**Security:** the desktop user has no password and passwordless sudo, and root has a shell on the
USB console without login. This is the author's choice for a device that only he touches. ssh only
accepts keys, and no key is installed: add your own to `~/.ssh/authorized_keys` if you want ssh.

## 6.3 Packages

`rootfs/packages.txt` is the device's `apt-mark showmanual` list (154 packages), minus the optional
ones below. It contains the build tools `configure.sh` needs on the device (gcc, meson,
ninja-build, pkg-config, libva-dev, libdrm-dev, ladspa-sdk) and the tools the author installed for
work on the device (apitrace, linux-perf, strace, tcpdump, evtest, gpiod, v4l-utils, vainfo,
glmark2-es2-wayland, gstreamer, ffmpeg). The first image on the iPad was built with a much shorter
list; the rest was installed later with `apt`. Package versions will be whatever trixie has on the
day you build.

### Optional, not installed

| Item | Why left out | How the author had it |
|---|---|---|
| Google Chrome (`google-chrome-stable`) | proprietary download | Google's arm64 apt repository (`/etc/apt/sources.list.d/google-chrome.sources`); uses VA-API decoding through `LIBVA_DRIVER_NAME=asahi` |
| Geekbench 6.7.1 | proprietary benchmark | unpacked to `/opt/geekbench/` |
| Widevine CDM 4.10.2662.3 | proprietary, from a ChromeOS image | extracted manually (Asahi Linux widevine-installer method) to `/var/lib/widevine`, plus Firefox configuration |
| `spotifast` | personal application | |
| wallpaper, clock format, colour scheme, battery percentage, mouse, app window sizes, folders | personal settings | from the author's dconf dump |

## 6.4 What configure.sh does

`configure.sh` runs as root in the target root, either in the chroot during the build
(`A12Z_MODE=image`, nothing is started) or later on the running iPad (`sudo A12Z_USER=... ./configure.sh`,
`A12Z_MODE=device`, then reboot). Steps:

| # | Step | Source |
|---|---|---|
| 1 | Install the overlay files (table 6.5) and the UCM link `/usr/share/alsa/ucm2/conf.d/apple-dispext/apple-dispext.conf -> ../../Apple/dispext/dispext.conf` | device snapshot; link from the author's command history |
| 1 | Append `LIBVA_DRIVER_NAME=asahi` to `/etc/environment` | author's command history |
| 2 | Build the speaker protection plugin `gcc -O2 -fPIC -shared -Wall -o j417_protect.so src/j417_protect.c -lm` to `/usr/lib/ladspa/j417_protect.so` | the author's `audio/install.sh` |
| 3 | Add the user to the group `pipewire` if it exists | author's command history |
| 4 | Swap: `fallocate -l 2G /swapfile; chmod 600; mkswap`, fstab `/swapfile none swap sw,pri=10 0 0`, plus the `swapspace` package | author's commands; in image mode a one-shot `a12z-swapfile.service` does it after the first-boot grow (2 GiB would not fit the shrunk image) |
| 5 | Enable `a12z-globe-fkeys`, `a12z-gpu-thermal`, `a12z-input-boost`, `a12z-powerkey`, `a12z-tabletmode`, `a12z-udc-guard`, `j417-rotate`, `swapspace`; unmask `sleep.target`/`suspend.target` (no-op on a fresh system) | the device's list of enabled units |
| 6 | Build and install the VA-API driver: AsahiLinux/asahi-va-driver commit `60e1558f1585ebc9519843cb753e957a7cbb1373` (2.0), `meson setup build && meson install -C build` to `/usr/lib/aarch64-linux-gnu/dri/asahi_drv_video.so` | author's command history (he copied the source over instead of downloading it) |
| 7 | Mesa: untar `mesa-g11.tar.gz` to `/`, `/etc/ld.so.conf.d/00-mesa-g11.conf` (`/opt/mesa-g11/lib`), copy the build's `asahi_icd.aarch64.json` to `/etc/vulkan/icd.d/`, `ldconfig` | author's commands |
| 8 | Firmware from your device: touch firmware to `/lib/firmware/apple/j417-mtfw.bin`; Wi-Fi/BT files renamed into `/lib/firmware/brcm/` (`brcmfmac4378b1-pcie.apple,mulana.*`, `brcmbt4378b1-apple,mulana-{u,m}.{bin,ptb}`) | the author's `/root/fwinst.sh` from the device |
| 9 | GNOME: install the Adaptive Brightness extension v34 into the user's `~/.local/share/gnome-shell/extensions/`, and set the hardware-related settings (table 6.6) | author's commands; values from the device's dconf dump |
| 10 | Only with `A12Z_DESKTOP=kde`: KDE Plasma, sddm and the Plasma configuration, see [6.8](#68-kde-plasma) | done by the author on the device on 2026-12-16; the script step itself has not run |

Debian's own Mesa stays installed; `/opt/mesa-g11` takes precedence through the ld.so configuration.
Rollback: delete `/etc/ld.so.conf.d/00-mesa-g11.conf` and `/etc/vulkan/icd.d/asahi_icd.aarch64.json`,
run `ldconfig`, restart gdm.

## 6.5 Overlay files

All from the device snapshot unless noted. Only comments were touched where they named the author.

| File | Purpose |
|---|---|
| `usr/local/bin/a12z-powerkey.py`, `etc/systemd/system/a12z-powerkey.service` | side button blanks/wakes the screen through GNOME's screen saver interface (under Plasma: `kscreen-doctor --dpms`), a tap wakes the dark screen, 3 s after blanking the system suspends (s2idle). It also handles the cover (lid switch) with a debounce: closed for 1 s → blank and suspend; a shorter "closed" from the hall sensor while the cover is folded is ignored (it used to put the iPad back to sleep right after waking, and the "opened" came before the sleep, so nothing woke it). Devices that go away (the keyboard after every resume) are looked up again; the service no longer ends, so the sleep hook's SIGUSR1 reaches it |
| `usr/local/bin/a12z-tabletmode.py` + `.service` | tablet mode switch: a uinput device that reports `SW_TABLET_MODE` = 1 while no physical keyboard is attached (USB, Bluetooth or Smart Connector) and 0 while one is. KWin and GNOME take it through libinput (touch-sized controls, on-screen keyboard, rotation). Written for this repository on 2026-12-16 |
| `usr/local/bin/a12z-globe-fkeys.py` + `.service` | F keys on the Smart Connector keyboard: Globe held + top row gives F1..F12 (left to right). The keyboard has no F keys or Fn layer of its own; Globe and the top row come from one input device, which this grabs and passes on through a uinput device (`A12Z Globe F keys`). Globe alone keeps its key (`KEY_KBD_LAYOUT_NEXT`, sent on release); letters and modifiers are not touched. Written for this repository on 2026-12-18 |
| `etc/systemd/system.conf.d/10-a12z-stop-timeout.conf` | `DefaultTimeoutStopSec=10s`: the root shell on the USB serial console cannot be ended while nobody reads it, and shutdown or restart waited 90 s for it |
| `usr/local/bin/a12z-autobrightness.py`, `etc/systemd/user/a12z-autobrightness.service` | KDE only: screen and keyboard brightness from the light sensor ([6.8](#68-kde-plasma)) |
| `kde/etc/...` | KDE only: sddm, KWin, screen locker, KWallet and PowerDevil defaults ([6.8](#68-kde-plasma)) |
| `usr/lib/systemd/system-sleep/a12z` | after resume, tells a12z-powerkey to switch the screen on (the kernel swallows the waking key press) |
| `etc/systemd/logind.conf.d/a12z.conf` | logind ignores the power key and the lid switch (a12z-powerkey handles both) |
| `etc/modules-load.d/a12z-uinput.conf` | loads `uinput` (a12z-powerkey's virtual wake key, a12z-globe-fkeys, a12z-tabletmode) |
| `usr/local/bin/a12z-gpu-thermal.py` + `.service` | limits the GPU's top performance states by die temperature (the firmware's own thermal limits are pinned by the driver) |
| `usr/local/bin/a12z-input-boost.py` + `.service` | raises the CPU clock floor during input when frames arrive late |
| `usr/local/sbin/a12z-udc-guard` + `.service` | keeps the USB gadget off the bus unless a USB host is attached (stopped 15-s stutters). The kernel has had a fix since; the service is still enabled on the device |
| `usr/local/sbin/a12z-boot-setup`, `a12z-boot-map`, `a12z-boot-lba`, `a12z-kernel-install` | boot volume for booting without a computer ([08-stick.md](08-stick.md)): create and mount `/boot`, write the map of its blocks on the NVMe, print the block of a volume in one piece (older form), install a kernel set. Not run by `configure.sh`; written on 2026-12-14, after the snapshot. They need `dosfstools` (in `packages.txt`) |
| `usr/local/sbin/a12z-usb-role` | manual switch of the USB-C data role (`host|device|auto|status`); not a service |
| `etc/udev/rules.d/61-a12z-accel.rules` | accelerometer mount matrix (screen rotation) |
| `etc/udev/rules.d/62-a12z-als.rules` | ambient light sensor scale 0.5 (rough calibration without a lux meter) |
| `usr/local/sbin/a12z-boost`, `etc/udev/rules.d/63-a12z-boost.rules` | the two top P cluster pstates (2316/2376 MHz, `turbo-mode` in the device tree) are on with mains power and off on battery: one busy core takes 3.0 W there against 1.4 W at 2136 MHz. `/etc/a12z-boost` with `on` or `off` fixes the choice (run `a12z-boost` after editing it) |
| `etc/pipewire/pipewire.conf.d/60-j417-speakers.conf` | the speaker sink "iPad-Lautsprecher": crossover, EQ and thermal/excursion protection |
| `etc/wireplumber/wireplumber.conf.d/51-j417.conf` | pins the speaker device to 4 channels S16LE 48 kHz, hides the raw device and the sense-data capture |
| `usr/local/sbin/j417-rotate.py` + `j417-rotate.service` | stereo follows the screen orientation (amp slot mixer controls) |
| `etc/systemd/system/user@.service.d/10-audio-rt.conf` | `LimitRTPRIO=95`, `LimitNICE=-19` for PipeWire (dropouts without) |
| `usr/share/alsa/ucm2/Apple/dispext/{dispext.conf,HiFi.conf}` | external display audio shows as "HDMI / DisplayPort" |
| `etc/environment.d/50-a12z-va.conf` | `LIBVA_DRIVER_NAME=asahi`, `MOZ_DISABLE_RDD_SANDBOX=1` (see 6.7) |
| `etc/firefox-esr/a12z-hwdec.js` | Firefox: VA-API decoding on, AV1 off. **From the author's repository, not in the snapshot** (the snapshot did not include `/etc/firefox-esr`) |
| `etc/ld.so.conf.d/00-mesa-g11.conf` | Mesa library path |
| `etc/vulkan/icd.d/asahi_icd.aarch64.json` | fallback only; normally the file from the Mesa tarball is used |
| `src/j417_protect.c` (not an overlay file) | source of the LADSPA speaker protection plugin |

`a12z-growfs.service`, `a12z-sshkeys.service`, `/etc/gdm3/daemon.conf`, `/etc/fstab` and the
serial-getty drop-in are written by `build-rootfs.sh`; their content matches the snapshot apart from
the user name.

### Left out of the overlay

From the device's `/usr/local/bin` and `/usr/local/sbin`:

- `testpat.py` (test picture for display CRC experiments), `*.bak-pre-*`, `__pycache__/`.
- `j417amp.py`: userspace amplifier initialisation from before the kernel driver existed; its service
  was removed later. It writes GPIO registers through `/dev/mem`. Not used by anything.

From the author's repository overlay: the experiment scripts (`amp.py`, `ampmaster.py`,
`ampsearch.py`, `combo.py`, `cut2.py`, `cut4.py`, `dispdump.py`, `fhtest.py`, `fmtcycle.py`,
`fmtlock.py`, `left2.py`, `lefttest.py`, `looptest.py`, `mclktry.py`, `noboost.py`, `pincfg.py`,
`pinds.py`, `plltest.py`, `portcut.py`, `portoff.py`, `porttry.py`, `pwtest.py`, `ratetest.py`,
`redfix.py`, `redrepro.py`, `rot.py`, `safefmt.py`, `sense.py`, `sense2.py`, `st.py`, `testkey.py`,
`vib.py`), the older top-level `a12z-powerkey.py`, `*.pre-run530` files, `widevine/`,
`firefox/a12z-gpu.js.removed-run503`, the extension zip (third-party; fetched instead), the touch
firmware (Apple-derived), and from `audio/`: `gen-speakers-conf.py` (generator of
`60-j417-speakers.conf`; the generated file is shipped as it runs), `prot_test.c`, `disp_test.c`,
`xotest.py`, `install.sh` (replaced by `configure.sh`).

From the snapshot's `/etc`: `environment.d/90atk-adaptor.conf`, `90qt-a11y.conf`,
`modules-load.d/modules.conf`, `sysctl.d/README.sysctl` (package defaults), and
`apt/sources.list.d/google-chrome.sources` (optional Chrome).

## 6.6 GNOME settings

The author set these per user with `gsettings`. `configure.sh` writes them as system-wide defaults
into the dconf database `local` (`/etc/dconf/db/local.d/00-a12z`, profile `/etc/dconf/profile/user`),
so they apply to `A12Z_USER` without a running session; a user can still change them.

| Key | Value | Why |
|---|---|---|
| `org.gnome.settings-daemon.plugins.power power-button-action` | `'nothing'` | a12z-powerkey handles the side button |
| `... idle-dim` | `false` | otherwise GNOME dims to about 30 % after a short idle time |
| `... ambient-enabled` | `false` | the extension does ambient brightness |
| `... sleep-inactive-ac-type`, `sleep-inactive-battery-type` | `'nothing'` | no automatic suspend; suspend only via the side button |
| `org.gnome.desktop.session idle-delay` | `uint32 0` | no automatic blanking |
| `org.gnome.desktop.screensaver lock-enabled` | `false` | the user has no password |
| `org.gnome.desktop.wm.preferences button-layout` | `'appmenu:minimize,maximize,close'` | window buttons for touch |
| `org.gnome.shell enabled-extensions` | `['adaptive-brightness@dmy3k.github.io']` | |
| `org.gnome.shell.extensions.adaptive-brightness keyboard-backlight-levels` | `[20, 14, 8, 4, 0]` | keyboard backlight of a Smart Connector keyboard per light range, in GNOME's 21 steps (100/70/40/20/0 %); the extension's default is 10 % and 5 % |
| `... keyboard-idle-timeout` | `30` | seconds without input until the keyboard backlight goes off |
| `org.gnome.shell.extensions.adaptive-brightness brightness-buckets` | the author's curve (see `configure.sh`) | lux to backlight, matched to the ALS scale |

## 6.7 Things to know

- **Speakers stay off unless you opt in.** The kernel keeps the speaker amplifiers off unless the
  kernel is booted with `snd_soc_j417.unsafe_speakers=1`, because the kernel has no speaker
  protection. The protection (thermal and excursion model with iPadOS's own parameters) runs in
  userspace, in the PipeWire filter chain `60-j417-speakers.conf`, which also does the crossover:
  woofers on channels 0/1, tweeters on channels 2/3. Applications must play through the
  "iPad-Lautsprecher" sink only; `51-j417.conf` hides the raw 4-channel device. Do not change
  "Full scale volts" (12.3, measured): a lower value makes the protection believe the speakers get
  less power than they do. If PipeWire or the plugin is not running, nothing protects the speakers.
  The sink names are German on the author's device and were kept as they run.
- **`MOZ_DISABLE_RDD_SANDBOX=1`** switches off the sandbox of Firefox's media decoder process,
  because it otherwise cannot open `/dev/media0` and `/dev/video0` and Firefox decodes in software.
  The author's deliberate trade-off. Remove the line from `/etc/environment.d/50-a12z-va.conf` to
  get the sandbox (and software decoding) back.
- The GPU needs the kernel boot arguments `agx.autostart=1 agx.stop_before_init=0` and the GPU
  firmware from iPadOS 16.6.1 (see the boot documentation); without them GNOME falls back to
  software rendering.
- First boot: `a12z-growfs.service` grows the file system, `a12z-sshkeys.service` creates ssh host
  keys, and in an image built with `configure.sh` `a12z-swapfile.service` creates `/swapfile`.
- Wi-Fi networks are set up in GNOME Settings as usual.

## 6.8 KDE Plasma

`A12Z_DESKTOP=kde` (for `build-rootfs.sh`, or `sudo A12Z_DESKTOP=kde A12Z_USER=<user> ./configure.sh` on a
running system) adds KDE Plasma 6.3 from Debian. This is what the author runs since 2026-12-16. It was done
on a system that already had GNOME, and GNOME stays installed; a Plasma-only package set has not been tried.

What step 10 of `configure.sh` does:

| What | How | Why |
|---|---|---|
| Packages | `packages-kde.txt` with `--no-install-recommends` (about 500 packages, 1.4 GB) | includes `qtwayland5`: the on-screen keyboard (maliit, Qt 5) crashes at start without it |
| Display manager | sddm instead of gdm3 (`/etc/X11/default-display-manager`, `display-manager.service`); `/etc/sddm.conf.d/10-a12z.conf`: automatic login into the session `plasma`, greeter on `kwin_wayland` | there is no X server and the user has no password |
| On-screen keyboard | `/etc/xdg/kwinrc`: maliit-keyboard as KWin's input method | shown in tablet mode when a text field has the focus |
| Tablet mode | `a12z-tabletmode.service` (installed for both desktops), KWin's `TabletMode=auto` | on while no keyboard is attached |
| Side button | PowerDevil's power button action is "do nothing" (`/etc/xdg/powerdevilrc`); `a12z-powerkey.py` blanks with `kscreen-doctor --dpms off` | same behaviour as under GNOME: blank, sleep after 3 s, wake by button or tap |
| Idle | no dimming, no automatic screen-off or sleep; closing the cover sleeps after 1 s through a12z-powerkey; PowerDevil's lid action is "nothing" (`powerdevilrc`), it reacted at once to a short false "closed" | as under GNOME |
| Lock, wallet | no automatic lock (`kscreenlockerrc`), KWallet off (`kwalletrc`) | the user has no password |
| Brightness | session service `a12z-autobrightness` (bound to `plasma-workspace.target`) | Plasma has no ambient light control. The screen follows a curve of lux and brightness points (default 40 % in the dark up to 100 % only above 10000 lux, because the top quarter of the backlight range takes about three times the power of everything below it). Moving the brightness slider stores the new value as your point for the current light in `~/.config/a12z-autobrightness.json` (once the slider stands still and the light is steady) and the regulation goes on from there; delete the file to get the default curve back. Keyboard backlight in five overlapping lux ranges: 100/70/40/20/0 %. The keyboard backlight goes off after 30 s without a key or touchpad event (`A12Z_KBD_IDLE`). The user must be in the group `input` |
| Scale | an autostart entry runs `kscreen-doctor output.eDP-1.scale.1.75` at the first login and removes itself | KWin starts at scale 1 on this panel. The author set the scale by hand; the autostart entry is this repository's addition and has not run |

Unchanged from the GNOME setup: Mesa (KWin reports OpenGL 4.0 on "Apple A12Z (G11G 11)" at 120 Hz), audio,
the speaker rotation service, logind's power key setting, the sleep hook.

Back to GNOME: `systemctl disable sddm; systemctl enable gdm3`, write `/usr/sbin/gdm3` to
`/etc/X11/default-display-manager`, restart.

Not checked under Plasma: an external display, logging out (shows the sddm greeter), long sleep periods.

