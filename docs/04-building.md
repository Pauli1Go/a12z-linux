# 4. Building the boot images

This chapter builds everything that runs on the iPad before and around Linux: the kernel, m1n1,
the initramfs, the device tree, the boot set that the tethered boot sends to iBoot, and the
patched Mesa for the root file system. The scripts are in `scripts/build/`, the container
definitions in `docker/`.

All scripts use the pinned upstream commits and the patch stacks of this repository. Nothing is
taken from a branch head, and every patch must apply: a patch that does not apply stops the build
with an error.

How far each step has actually been run in this cleaned form is listed in `STATUS-build.md`.
Read it before you rely on a step.

## 4.1 Overview

| Step | Script | Runs in | Output |
|---|---|---|---|
| Container images | `docker build` (4.3) | host | images `a12z-builder`, `a12z-mesa-builder` |
| Dependencies | `deps.sh` | host | `build/badapple`, `build/hoolock-docs`, `build/linux-apfs-rw`, `build/m1n1` and `build/avd-fw` (both patched) |
| Video decoder firmware | `build-avd-fw.sh` | `a12z-builder` | `out/avd-fw/apple/avd-fw-v2-clover.bin` |
| Kernel | `build-kernel.sh` | `a12z-builder`, volume `a12z-src` | `out/kernel/Image.gz`, `kernel.config`, `kernel.version` |
| m1n1 | `build-m1n1.sh` | `a12z-builder` | `out/m1n1/m1n1-idevice.macho`, `monitor-stub.macho` |
| Initramfs | `build-initramfs.sh` | `a12z-builder` | `out/initramfs/initramfs.gz`, `CONTENTS.txt` |
| Boot set | `pack.sh` | `a12z-builder` + host (`ipsw`) | `out/boot/<set>/` |
| Mesa | `build-mesa.sh` | `a12z-mesa-builder`, volume `a12z-mesa` | `out/mesa/mesa-g11.tar.gz` |

Every script can be called directly from the repository root, or through
`make -C scripts/build <target>` (targets: `images deps avd-fw kernel m1n1 initramfs pack all
mesa kernel-clean mesa-clean clean`). Each script runs on the host and starts its own
container; you never need to enter a container by hand.

The boot chain these images belong to:

1. the exploit board puts the iPad into pwned DFU and sends the patched iBSS (iPadOS 18.6.2);
2. iBoot recovery receives `devicetree.img4` and `trustcache.img4`, then the personalised GPU and
   SIO firmware, then `kernelcache.img4` (last: a firmware upload overwrites iBoot's load buffer)
   and `bootx`;
3. the "kernelcache" is m1n1 with the boot arguments, the device tree, `Image.gz` and the
   initramfs appended; m1n1 completes the device tree from Apple's and starts Linux;
4. the initramfs maps the root image on the internal NVMe with dm-linear and switches to it.

The GPU and SIO firmware go into the initramfs as plain Mach-Os (`agx-g11g-20G81.bin`,
`sio-t8027.bin` from `scripts/fetch-firmware.sh`); the kernel loads them itself, so no ticket is
needed. The optional hold step with personalised IMG4s is covered in the boot chapter.

## 4.2 Prerequisites

Host:

- An arm64 machine is what the author used (an Apple silicon Mac with Docker Desktop). The images
  must be arm64 because the initramfs takes its static busybox from the builder image and
  `a12z-dmlinear` is compiled there. On an x86_64 host the scripts pass `--platform linux/arm64`,
  which needs QEMU/binfmt emulation; that combination has not been tested and will be slow.
- `docker`, `git`, `bash`, `make`, `python3`.
- `ipsw` (github.com/blacktop/ipsw) for the IMG4 steps in `pack.sh`. The from-scratch run used
  `ipsw` 3.1.758; other versions have not been checked.
- Network access to github.com and gitlab.freedesktop.org (clones), deb.debian.org and
  sh.rustup.rs (image builds).

Inputs you have to provide yourself (never part of this repository; the `FW_DIR` layout is
specified in `docs/fw-dir-layout.md`):

| Variable | What | Needed by | Where it comes from |
|---|---|---|---|
| `FW_DIR` (default `./fw`) | `apple/j417-mtfw.bin` (touch), `apple/t8027-usb3-sram.bin` (USB3 PHY table), `brcm/` (Wi-Fi/Bluetooth), `a12z-root.extents` (root map) | initramfs | `scripts/fetch-firmware.sh` and the install chapter. Each file is optional; what is missing is left out with a note |
| `IBSS_IM4P` | `Firmware/dfu/iBSS.j417.RELEASE.im4p` of iPadOS **18.6.2 (22G100)** for iPad8,9 | `pack.sh`, once | not needed after `scripts/fetch-firmware.sh`: `pack.sh` takes `$FW_DIR/out/iBSS.patched.raw`. m1n1 does not start under the newer iBoot, so do not use the iBSS of a current release |
| `DT_IM4P` | `Firmware/all_flash/DeviceTree.j417ap.im4p` of iPadOS 27.2.1 (24B156) or 18.6.2 (22G100) | `pack.sh`, once | defaults to the 24B156 file that `scripts/fetch-firmware.sh` downloaded into `$FW_DIR`. Both have booted (see `STATUS-build.md`) |

`a12z-root.extents` describes where your root image lies on your iPad's NVMe. It is produced
during installation and is specific to one device and one copy of the image; the header comment
of `initramfs/a12z-dmlinear.c` documents the format (`store`, `ext4` and `ext` lines).
`build-initramfs.sh` refuses a file that lacks any of the three kinds of lines. Without the file
the initramfs stays in its diagnostic shell on the USB ACM console, which is what the
installation needs before the root image exists.

## 4.3 Container images and volumes

From the repository root:

    docker build --platform linux/arm64 -t a12z-builder docker/builder
    docker build --platform linux/arm64 -t a12z-mesa-builder docker/mesa
    docker volume create a12z-src

or `make -C scripts/build images`. The `a12z-mesa` volume is created by Docker on first use;
`build-kernel.sh` also creates `a12z-src` if it does not exist.

The author's recorded commands were `docker build -t a12z-builder docker`,
`docker build -t a12z-mesa-builder mesa` (the Dockerfiles then lived in those directories) and
`docker volume create a12z-src`; `--platform linux/arm64` was added here so that an x86_64 host
does not silently build an x86 image. On an arm64 host it changes nothing.

- `a12z-builder` (`docker/builder/Dockerfile`): Debian trixie with clang/lld/llvm, the kernel
  build dependencies, `device-tree-compiler`, `python3-construct`, `cpio`, `busybox-static`, and
  Rust stable from rustup (minimal profile, `rust-src`, target `aarch64-unknown-none-softfloat`)
  for m1n1.
- `a12z-mesa-builder` (`docker/mesa/Dockerfile`): Debian trixie with deb-src enabled,
  `apt-get build-dep mesa`, `git`, `ccache`.
- Volume `a12z-src` holds the kernel tree at `/src/linux`. It is a volume and not a bind mount
  because the kernel tree needs a case-sensitive file system, which a macOS bind mount is not.
- Volume `a12z-mesa` holds the Mesa tree and its build directory at `/src/mesa`.

Neither image pins package versions or the Rust toolchain: Debian trixie and rustup "stable" are
whatever they are on the day you build. See `STATUS-build.md`.

On the author's Mac the Mesa image took about two minutes to build (log file timestamps).

## 4.4 Dependencies: `deps.sh`

    scripts/build/deps.sh

Clones, each at exactly one commit (shallow fetch of the full hash), into `build/`:

| Directory | Upstream | Commit | Used for |
|---|---|---|---|
| `build/badapple` | https://github.com/kieroid/badapple.git | 06092a2b7647ddc26b79308a1cebd0ff778fa3da | `tools/iboot-image4-patch.py` (iBSS patch), `include/` (dt-bindings headers for the DTS) |
| `build/hoolock-docs` | https://github.com/HoolockLinux/docs.git | 23ebe1fbc375599221553a7e1815e5de182a6b42 | `config_16k` (kernel config base), `binaries/im4m/0x8015.im4m` (filler manifest) |
| `build/linux-apfs-rw` | https://github.com/linux-apfs/linux-apfs-rw.git | e9bd164b346c1cfae8bf4cb199ee41eef3438e30 | built into the kernel as `fs/apfs` |
| `build/m1n1` | from `m1n1/BASE` (HoolockLinux/m1n1) | d5a10ac52a6468484854419a6c5130f1d62073eb | m1n1, patched with `m1n1/patches/m1n1-*.patch` |
| `build/avd-fw` | from `avd-fw/BASE` (https://github.com/AsahiLinux/avd-fw.git) | c870554fce20b9ee5ac46885c698d11e6a313948 | video decoder firmware source, patched with `avd-fw/patches/avd-fw-*.patch` |

The badapple patches that this work builds on are already part of the patch stacks here
(`*-00xx`), so badapple is cloned only for its tools and headers.

The filler manifest `0x8015.im4m` is an IM4M for a different device. iBSS accepts it because
`iboot-image4-patch.py` makes iBSS's image4 property callback return success; that is what lets
an unsigned m1n1 boot at all.

An existing clone at a different commit is not touched; the script stops and asks you to remove
it. Re-running is safe. The patched state of `build/m1n1` is recorded in `build/m1n1/.a12z-patches`
(a hash over the patch stack); if `m1n1/patches` changes, `deps.sh` resets the tree to the base
commit and applies the whole stack again. `build/avd-fw` is handled the same way.

Alternative to the patch stacks: the forks `github.com/Pauli1Go/HoolockLinux` and
`github.com/Pauli1Go/m1n1` carry the same state as branch `a12z`. The scripts do not use them;
they are convenient for browsing history or for building outside these scripts. If you use them,
`scripts/build/apply-patches.sh <linux|m1n1|mesa> <checkout>` is the way to check that a checkout
of the base commit plus the stack gives the same tree.

## 4.5 Kernel: `build-kernel.sh`

    scripts/build/build-kernel.sh

In `a12z-builder`, with `a12z-src` at `/src` and the repository at `/work`:

1. Clones HoolockLinux/linux at `6831bc701a6ce059e71e5aaa9488c9195bea6927` (from `linux/BASE`,
   Linux 7.3-rc1 based) into `/src/linux`, if not there yet.
2. Applies `linux/patches/linux-*.patch` in name order with `git apply` (badapple's `linux-00xx`
   first, then this repository's `linux-01xx`). Stops at the first failure. The applied stack is
   recorded in `/src/linux/.a12z-patches`; a changed stack resets the tree and applies everything
   again.
3. Copies linux-apfs-rw into `fs/apfs`, writes its `Kconfig`/`Makefile` and hooks it into
   `fs/Kconfig` and `fs/Makefile` (`CONFIG_APFS_FS=y`).
4. `.config` = `build/hoolock-docs/config_16k`, merged with `linux/config.fragment` by
   `scripts/kconfig/merge_config.sh -m`, then `make LLVM=1 ARCH=arm64 olddefconfig` and
   `make LLVM=1 ARCH=arm64 -j<n> Image.gz dtbs`. Modules are built only if the config contains
   `=m` (it does not).
5. Copies `Image.gz`, `.config` and `git log --oneline -1` to `out/kernel/`.

`AVD_FW_DIR` (default `out/avd-fw`) must contain `apple/avd-fw-v2-clover.bin`. The config fragment
links that file into the kernel image (`CONFIG_EXTRA_FIRMWARE="apple/avd-fw-v2-clover.bin"`); the
fragment's `CONFIG_EXTRA_FIRMWARE_DIR` names the author's directory and is replaced by
`AVD_FW_DIR` while merging. The script stops if the file is missing. `JOBS` overrides the number
of parallel jobs.

On the author's Apple silicon Mac a full build, including the shallow clone, took about four minutes (log
file timestamps). Expect `kernel.version` to start with `6831bc701`; the author's kernel banner reads
`7.3.0-rc1-g6831bc701a6c`.

## 4.6 Video decoder firmware: `build-avd-fw.sh`

The AVD driver (linux-0140) needs firmware for the decoder's Cortex-M3. This is **not** Apple's
firmware: it is Asahi Linux's open avd-fw (`avd-fw/BASE`, commit c870554) plus the A12Z "Clover"
patch `avd-fw/patches/avd-fw-0001-a12z-clover.patch`. The
patch's tunables table (102 entries) was derived by running Apple's Clover firmware init in an
emulator; Apple's binary itself is not used or shipped.

    scripts/build/build-avd-fw.sh

It builds from `build/avd-fw`, which `deps.sh` cloned and patched (it refuses a tree patched with
an older stack); `AVD_FW_SRC=<dir>` selects another, already patched tree. The script
compiles the Clover variant of hardware version 2 with clang
(`--target=arm-none-eabi -mcpu=cortex-m3`, H.264/HEVC/VP9 on, AV1 off), checks that the vector
table is at address 0, and writes `out/avd-fw/apple/avd-fw-v2-clover.bin` padded to 0x8000 bytes.
Applying the patch to a fresh checkout of the base commit gives the author's source tree file for
file. If you already have a built
`avd-fw-v2-clover.bin`, put it at `<dir>/apple/avd-fw-v2-clover.bin` and pass
`AVD_FW_DIR=<dir>` to `build-kernel.sh` instead.

## 4.7 m1n1: `build-m1n1.sh`

    scripts/build/build-m1n1.sh

Runs in `a12z-builder`, in `build/m1n1`:

    make RELEASE=1 CHAINLOADING=1 USE_CLANG=1 BUILDSTD=1 ARCH=aarch64-none-elf

and copies `build/m1n1-idevice.macho` (the payload iBoot boots as a kernelcache; it must be a
Mach-O), `build/m1n1.bin` (the raw image a first-stage m1n1 chainloads, [08-stick.md](08-stick.md))
and `build/monitor-stub.macho` (packed into the IMG4 with `--extra`) to `out/m1n1/`. This
is exactly the invocation that built the m1n1 the author booted on 2026-12-12; no extra flags. The
script refuses to build if `m1n1/patches` changed since `deps.sh` patched the tree.

## 4.8 Initramfs: `build-initramfs.sh`

    FW_DIR=./fw scripts/build/build-initramfs.sh

`pack.sh` runs this itself; call it alone only to inspect the result. Contents:

| Path in the initramfs | Source | Condition |
|---|---|---|
| `/bin/busybox` | `busybox-static` of the builder image | always |
| `/init` | `initramfs/init` | always |
| `/lib/firmware/apple/j417-mtfw.bin` | `$FW_DIR/apple/j417-mtfw.bin` | if present |
| `/lib/firmware/apple/t8027-usb3-sram.bin` | `$FW_DIR/apple/t8027-usb3-sram.bin` | if present |
| `/lib/firmware/brcm/*` | `$FW_DIR/brcm/` | if present |
| `/bin/a12z-dmlinear` | `initramfs/a12z-dmlinear.c`, `gcc -static -O2` | if `$FW_DIR/a12z-root.extents` exists |
| `/etc/a12z-root.extents` | `$FW_DIR/a12z-root.extents` | if present |

The archive is `find . | sort | cpio -o -H newc -R 0:0 | gzip -9`. `out/initramfs/CONTENTS.txt`
lists the SHA-256 of every file in it. The touch, Wi-Fi/Bluetooth and USB drivers are built into
the kernel and probe before the root file system is mounted, which is why their firmware has to be
in the initramfs (the root file system needs its own copy of the touch firmware for resume; that
belongs to the root file system chapter).

## 4.9 Boot set: `pack.sh`

    FW_DIR=./fw BOOTSET=a12z scripts/build/pack.sh

After `scripts/fetch-firmware.sh` nothing else is needed: the patched iBSS and the DeviceTree are
taken from `$FW_DIR`. `IBSS_IM4P` and `DT_IM4P` override that.

Steps:

1. Container: `cpp -nostdinc -Ibuild/badapple/include -Idts -undef -D__DTS__ -x assembler-with-cpp
   dts/t8027-j417.dts`, then `dtc` -> `out/boot/work/t8027-j417.dtb`; then `build-initramfs.sh`.
2. Host, once (cached in `out/boot/common/`):
   - `iBSS.patched.raw` copied from `$FW_DIR/out/`, or, if that does not exist,
     `ipsw img4 im4p extract` of `IBSS_IM4P`, then
     `python3 build/badapple/tools/iboot-image4-patch.py iBSS.raw iBSS.patched.raw`;
   - `ipsw img4 im4p extract` of the DeviceTree, then
     `ipsw img4 create --input DeviceTree.j417ap.bin --type rdtr --im4m 0x8015.im4m`;
   - the 24-byte empty trust cache, `ipsw img4 create --type rtsc --im4m 0x8015.im4m`.
3. Host, every time: `m1n1-linux.macho` = `m1n1-idevice.macho` + the line
   `chosen.bootargs=<boot arguments>` + DTB + `Image.gz` + `initramfs.gz`, then
   `ipsw img4 create --input m1n1-linux.macho --type rkrn --compress lzss --extra
   monitor-stub.macho --im4m 0x8015.im4m --output kernelcache.img4`.
4. iBoot rejects a kernelcache whose size is a multiple of 64 bytes (the USB packet size; the
   error is "Kernelcache image not valid"). If that happens, `pack.sh` appends a blank to the
   boot arguments and packs again until the size is not a multiple of 64. This is the author's
   workaround and is kept as is.
5. Writes `stage2.bin` (`m1n1.bin` + the same payload as in step 3) for the boot volume on the
   iPad. With `A12Z_BOOT_MAP=<block>` it also writes `kernelcache-stage1.img4`: a m1n1 with the
   line `chainload=a12zmap:<block>;*`, wrapped by `lzss-literal.py` in an LZSS container that holds
   literals only (iBoot unpacks it as usual, and xz shrinks it to 266 KB for the board's flash;
   real LZSS output would stay at 340 KB). The same multiple-of-64 rule applies; here a blank
   line behind the variable changes the size (that retry was not exercised). See
   [08-stick.md](08-stick.md).
6. Copies `iBSS.patched.raw`, `devicetree.img4`, `trustcache.img4` and `kernelcache.img4` to
   `out/boot/<BOOTSET>/` and writes `BOOTARGS.txt`, `SHA256SUMS` and `BUILDINFO.txt` there.

Packing takes seconds. To regenerate the one-time images (for example to switch the DeviceTree),
delete `out/boot/common/` and run `pack.sh` again (with `DT_IM4P` for another DeviceTree).

### Boot arguments

Default:

    earlycon console=tty0 ignore_loglevel panic=0 clk_ignore_unused agx.autostart=1
    agx.stop_before_init=0 agx.init_every=0 agx.pipeline=2 agx.ktrace=0 agx.cached=63
    agx.rn_blocks=512

`agx.autostart=1 agx.stop_before_init=0` start the GPU firmware (needed for the GPU); the other
`agx.*` values are the author's current tuning. `BOOTARGS=...` replaces the whole line,
`EXTRA_BOOTARGS=...` appends to it (for example `a12z_root=0` to stay in the initramfs for one
boot).

**Speakers are off by default.** The speaker driver has no speaker protection in the kernel: no
limiter, no voltage/current sense feedback and no crossover, so full-scale audio can damage the
speakers. Without the parameter the driver leaves them disabled and logs a warning. The author
boots with `snd_soc_j417.unsafe_speakers=1` and relies on the protection chain installed in the
root file system (a PipeWire filter chain with the `j417_protect` LADSPA plugin; see the root file
system chapter). Turn
it on only after that chain is installed, and at your own risk:

    SPEAKERS=1 scripts/build/pack.sh

This appends `snd_soc_j417.unsafe_speakers=1`, which reproduces the author's current command line
exactly.

**Sensors come through Apple's AOP firmware by default.** The motion sensor (BMI282), the two light
sensors (CT720), the compass and the barometer hang off the always-on processor (AOP). The device
tree enables the AOP mode: the kernel loads `apple/aop-ipad8b.bin` from the initramfs (fetched by
`fetch-firmware.sh`, see [03-firmware.md](03-firmware.md)), starts the AOP and reads the sensors
through its services (`apple-aop-als`, `apple-aop-imu`, `apple-aop-compass`, `apple-aop-pressure`;
IIO devices `ct720` x2, `bmi282`, `hscdtd602a`, `bmp284`). The firmware then owns the AOP's I2C and
SPI buses, so Linux's own drivers for those sensors are disabled. A running AOP cannot be loaded a
second time; it keeps running through s2idle. Without the firmware file there are no sensors in
this mode. To get the earlier behaviour (AOP stopped, Linux drives the buses itself: accelerometer,
gyroscope and light sensors, but no compass and no barometer), build the device tree with

    DTS_DEFS=-DA12Z_NO_AOP scripts/build/pack.sh

**Wi-Fi + Cellular model (iPad8,10, board J418).** It has the Wi-Fi/Bluetooth module `mulanb` instead of
`mulana`; build the device tree with

    DTS_DEFS=-DA12Z_J418 scripts/build/pack.sh

and the root file system with `A12Z_WLAN_MODULE=mulanb` ([06-rootfs.md](06-rootfs.md)). Everything else
is the same, including Apple's J417 DeviceTree from `fetch-firmware.sh`. The modem is left alone.
Run on one A2068.

Other switches of the device tree, all on by default: `-DA12Z_NO_HALL` (cover hall sensor as a lid
switch), `-DA12Z_NO_SMART_CONNECTOR` (Smart Connector keyboards) and `-DA12Z_NO_SMC_POWEROFF` (power-off
through the SMC); see [07-booting.md](07-booting.md).

The sensor values are not factory-calibrated: the firmware runs with its `nCal` patchbay entry at 1
("no calibration"), because the per-device calibration lives in syscfg and is not passed on.

## 4.10 Mesa: `build-mesa.sh`

    scripts/build/build-mesa.sh

In `a12z-mesa-builder` with volume `a12z-mesa` at `/src`:

1. Fetches Mesa `24a0a3bddf5588d7f087e8f40658ba5e17af6094` from gitlab.freedesktop.org into
   `/src/mesa` (once).
2. Applies `mesa/patches/mesa-0001` ... `mesa-0012` in order (`mesa-0001-asahi-g11` is
   badapple's G11 support, the rest is A12Z work). Applied patches are tracked by name and hash
   in `/src/mesa/.a12z-applied`; a patch that does not apply, or one that changed after it was
   applied, stops the build.
3. `meson setup build . --prefix=/opt/mesa-g11 --libdir=lib -Dgallium-drivers=asahi,llvmpipe
   -Dvulkan-drivers=asahi -Dplatforms=x11,wayland -Dglx=dri -Degl=enabled -Dgbm=enabled
   -Dgles1=enabled -Dgles2=enabled -Dopengl=true -Dglvnd=enabled -Dllvm=enabled
   -Dshared-llvm=enabled -Dvideo-codecs= -Dgallium-va=disabled -Dgallium-rusticl=false
   -Dtools=asahi -Dbuildtype=release` (only when `build/` does not exist yet), `ninja -C build`.
4. `meson install --strip` into a staging directory, packed as `out/mesa/mesa-g11.tar.gz`
   (contains `opt/mesa-g11`); `out/mesa/LIBS.sha256` lists the libraries.

On the author's Mac a build took about two minutes (log file timestamps). Installing the tarball
on the iPad (`/opt/mesa-g11`, an `ld.so.conf.d` entry, the Vulkan ICD file) is part of the root
file system chapter; Debian's own Mesa stays installed alongside.

If a Mesa patch changed: `make -C scripts/build mesa-clean mesa` (drops the volume and builds from
scratch).

## 4.11 Rebuilding after a change

| You changed | Run |
|---|---|
| Boot arguments only | `pack.sh` with `BOOTARGS`/`EXTRA_BOOTARGS`/`SPEAKERS` |
| `dts/t8027-j417.dts` | `pack.sh` |
| `initramfs/init`, `initramfs/a12z-dmlinear.c`, anything in `FW_DIR` (for example a re-dumped `a12z-root.extents`) | `pack.sh` |
| `linux/config.fragment` | `build-kernel.sh`, `pack.sh` |
| A patch in `linux/patches` | `build-kernel.sh` (resets the tree, re-applies all patches, kbuild rebuilds what changed), `pack.sh` |
| A patch in `avd-fw/patches` | `deps.sh`, `build-avd-fw.sh`, `build-kernel.sh`, `pack.sh` |
| A patch in `m1n1/patches` | `deps.sh` (re-patches `build/m1n1`), `build-m1n1.sh`, `pack.sh` |
| A patch in `mesa/patches` | `make -C scripts/build mesa-clean mesa` |
| iBSS or DeviceTree | delete `out/boot/common/`, then `pack.sh` (with `IBSS_IM4P`/`DT_IM4P` if they are not the fetched ones) |

Experimenting directly in the kernel tree: as long as `linux/patches` is unchanged,
`build-kernel.sh` does not touch the tree, so you can edit files in the volume, for example with

    docker run --rm -it -v a12z-src:/src a12z-builder bash

and rebuild with `build-kernel.sh`. Turn the result into a patch (`git -C /src/linux diff`) before
you change `linux/patches`, because the next stack change resets the tree.
`make -C scripts/build kernel-clean` drops the volume entirely.

Each boot set is a separate directory; give a new `BOOTSET` name to keep the previous set for
comparison.

## 4.12 Verifying the result

Next to the boot set, `pack.sh` writes:

- `SHA256SUMS`: SHA-256 of the four files that are sent to the iPad (`devicetree.img4`,
  `iBSS.patched.raw`, `kernelcache.img4`, `trustcache.img4`), in the same format as the author's
  boot sets. Check with `shasum -a 256 -c SHA256SUMS` (or `sha256sum -c`) inside the directory.
- `BOOTARGS.txt`: the exact boot arguments, including any blanks the 64-byte workaround added.
- `BUILDINFO.txt`: base commits, hashes of the applied patch stacks, `kernel.version`, the `ipsw`
  version, the SHA-256 of every component (m1n1, monitor stub, DTB, `Image.gz`, kernel config,
  initramfs, the unwrapped payload) and of every file inside the initramfs.

What to compare with another build:

- The patch stack hashes and base commits in `BUILDINFO.txt` must be identical; the scripts stop
  if any patch fails, so identical hashes mean identical sources.
- `out/kernel/kernel.config` should be identical for the same image versions.
- The DTB and `iBSS.patched.raw`, `devicetree.img4`, `trustcache.img4` should be identical for
  the same inputs and the same `ipsw` version (they were, in the from-scratch run).
- `Image.gz`, the m1n1 Mach-O, the initramfs and therefore `kernelcache.img4` are **not** expected
  to be byte-identical between machines or even between two runs: the kernel embeds build time
  and host, the cpio archive carries file times, and the compiler and Rust toolchain in the
  images are not pinned. Compare inputs and behaviour, not these hashes. The video decoder firmware
  and the Mesa libraries did come out byte-identical in the from-scratch run.
- `kernelcache.img4` size must not be a multiple of 64 (`pack.sh` guarantees it).
- `out/initramfs/CONTENTS.txt` shows which firmware files actually went in; a missing touch or
  Wi-Fi file is the usual reason for "touch/Wi-Fi does not work".
