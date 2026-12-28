# 8. Booting without a computer (boot volume on the NVMe, stick firmware)

> **Status:** run on the author's device and rig on 2026-12-14. The first-stage m1n1 loading the
> rest from the NVMe booted every time. The stick firmware with AutoDFU booted the iPad 6 of 6
> times with the computer doing nothing but loading the firmware; the variant without AutoDFU ran
> once, with DFU still entered by the rig. **Not tested:** DFU by buttons with the plain variant,
> m1n1's boot menu, the fallback with an empty or damaged boot volume, and the cleaned scripts of
> this repository in exactly this form (the author's own copies of the same commands were used).
> Details in [../STATUS-boot.md](../STATUS-boot.md).

Up to here the computer sends everything on every boot ([07-booting.md](07-booting.md)): the iBSS
and about 15 MB of kernelcache. This chapter moves the large part onto the iPad and the small part
into the board's flash:

    board flash (2 MB)                            iPad NVMe
    exploit, iBSS, device tree, trust cache,      /boot (FAT volume in a file of the Linux root):
    first-stage m1n1                       ──>    stage 2 = m1n1 + bootargs + DTB + kernel + initramfs

The first-stage m1n1 reads the newest stage-2 file from the boot volume and starts it. A kernel
update is then a file copy on the iPad. The computer flow of chapter 7 keeps working and is the
fallback.

You need a working installation first: chapters 1 to 7, booted at least once from the computer.
The stick needs no GPU or SIO images: the kernel loads that firmware itself. Only with
`WITH_HOLD=1` does `stick-images.sh` add the personalised images from an earlier boot with
`hold-gfx-sio.sh`, and the stick then sends them like the hold step. The stage 2 on the iPad must then
carry a kernel with the firmware loaders (patches `linux-0158`/`0159`, from 2026-12-14 on); with an
older stage 2 a stick without these images boots without GPU and sound. Install the new stage 2
first (8.2), then flash the stick.

> The block map (patch `m1n1-0104`, `a12z-boot-map`) is newer than those boots. On 2026-12-22 the
> plain variant booted an iPad8,10 from a boot volume in 32 pieces: DFU by buttons, the board on a
> charger, no computer. One boot so far. m1n1's own loader code, built for the host, reads a file
> scattered over 331 pieces and refuses damaged maps (`tests/test_boot_map.py`).

## 8.1 The boot volume

The iPad's NVMe has a single APFS container and no room for a partition, and the container cannot
be resized ([05-storage.md](05-storage.md)). So the boot volume is a 64 MiB **file in the Linux
root file system**, `/a12z-boot.img`, holding a FAT16 volume labelled `A12ZBOOT`. Linux mounts it
at `/boot` through a loop device. m1n1 does not know ext4 or APFS, and on a
full iPad there may be no contiguous 64 MiB left. So a second file of one block, `/a12z-boot.map`,
lists the pieces of `/a12z-boot.img` as blocks of `nvme0n1`. m1n1 is told that one block number, reads
the list (with a checksum) and sees the FAT volume through it.

Nothing here writes to APFS. m1n1's storage access is read only, and it refuses a volume whose
label is not `A12ZBOOT`.

On the running iPad, as root (the scripts are installed by `rootfs/configure.sh`; on an
older installation copy them from `rootfs/overlay/usr/local/sbin/` and `apt install dosfstools`):

```sh
a12z-boot-setup
```

It creates the file, formats it, writes the map, adds the `/boot` line to `/etc/fstab`, mounts it and
prints the map's block number, which it also stores in `/etc/a12z-boot.lba`. You need that number in 8.2.

Rules:

- Do not delete or move `/a12z-boot.map`: its block number is built into the stick's first stage.
  With a wrong number m1n1 finds no valid map, shows a message and restarts into iPadOS.
- If you recreate `/a12z-boot.img`, run `a12z-boot-map`. It rewrites the map in place, and the stick
  keeps working. `a12z-kernel-install` checks the map on every call.
- The block number depends on your device and installation.

**Installations from before the map** have `/a12z-boot.img` but no `/a12z-boot.map`. Copy the new
scripts, `a12z-boot-map` included, and run `a12z-boot-map` once; until then `a12z-kernel-install`
refuses to work. A stick built with `A12Z_BOOT_LBA` keeps working as long as `/a12z-boot.img` does not
move. `a12z-kernel-install` no longer checks that for it, so rebuild the first stage with
`A12Z_BOOT_MAP` (8.2 and 8.3) when you can.

## 8.2 Build the two stages

On the build machine, with the block number from 8.1:

```sh
A12Z_BOOT_MAP=<block> scripts/build/pack.sh
```

Besides the usual boot set ([04-building.md](04-building.md#49-boot-set-packsh)) this writes

| File | Content | Goes to |
|---|---|---|
| `stage2.bin` | raw m1n1 + bootargs + DTB + `Image.gz` + initramfs (about 14 MB) | the iPad's `/boot` |
| `kernelcache-stage1.img4` | m1n1 with `chainload=a12zmap:<block>;*` (about 1.2 MB, 266 KB as xz) | the board's flash, or sent by the computer |

Install stage 2 on the iPad:

```sh
scp out/boot/a12z/stage2.bin root@<ipad>:/root/
ssh root@<ipad> a12z-kernel-install /root/stage2.bin
```

`a12z-kernel-install` copies the file to `/boot` under a dated name, compares it, and keeps the
three newest sets. m1n1 boots the newest `.bin` by its FAT time stamp. Holding **volume down**
while m1n1 starts opens a menu of all sets (volume keys move, the top button boots); the menu is
badapple's and was not tried on this iPad.

You can test the first stage from the computer before touching the board: copy
`kernelcache-stage1.img4` over `kernelcache.img4` in a copy of the boot set and boot it as in
chapter 7. The kernelcache upload then takes about 1 s instead of a minute.

## 8.3 Build the stick firmware

Collect the images:

```sh
scripts/boot/stick-images.sh a12z /path/outside/any/repository/stick-images
```

Then build the firmware from the `usbliter8-t8027` repository (branch `passthrough`, its README
has the full command) with `-DUSBLITER8_STICK=1 -DSTICK_IMAGES=<that directory>`. There are two
variants:

| | plain board ([01-rig-hardware.md](01-rig-hardware.md)) | rig with the USB-PD circuit ([appendix](appendix-autodfu-rig.md)) |
|---|---|---|
| extra option | none | `-DUSBLITER8_STICK_PD=1` |
| how the iPad gets into DFU | you, by the buttons, before the board starts | the board, over USB-PD |
| a failed attempt | red LED: force restart, DFU, restart the board | the board starts over, up to 4 attempts |
| size, of 2 097 152 B (without GPU/SIO images) | 1 846 940 B | 1 855 856 B |
| size with `WITH_HOLD=1` (GPU and SIO images) | 2 033 444 B | 2 042 360 B |

The images are Apple's or bound to your iPad (with `WITH_HOLD=1` the GPU and SIO images carry your
ticket). The directory and the built `.uf2` must stay private.

Flash it with `picotool load -v -x build-stick/usbliter8.uf2` (board in BOOTSEL). If you later
load a smaller firmware over it and `picotool info` reports "Block loop is not valid", run
`picotool erase` first.

## 8.4 Booting

Plain board: put the iPad into DFU and move it to the board as in
[07-booting.md](07-booting.md#72-step-by-step), steps 1 and 2. The board does the rest; there is
no step 3 on the computer.

Rig with PD: start the board (power it, or `picotool reboot`). **Every start of this variant
sends the AutoDFU request**, also when the iPad is running Linux or iPadOS, so do not restart the
board while you want the iPad to keep running.

| LED | Meaning |
|---|---|
| orange, blinking then steady | starting, waiting for the iPad |
| magenta | AutoDFU over USB-PD (PD variant) |
| blue | exploit |
| cyan, blinking | sending the images (about 27 s) |
| green | `bootx` sent, m1n1 takes over |
| red | failed and out of attempts |

After `bootx` the board is the passthrough again: a computer on its USB-C port sees the iPad's
Linux USB gadget as before, but none is needed. Until Linux brings USB up, the board shows its
status device `2e8a:4747`; that is normal here, not a failure. `scripts/boot/sticklog.py` on a
connected computer prints the firmware's log.

Times on the author's rig (PD variant, from the start of the board to ssh, including the iPad's
restart out of Linux): 65 s, of which 21 s are the uploads (73 s and 27 s with the GPU and SIO
images); about 50 s more when the firmware needs a second attempt. The variant without PD took 53 s
from loading the firmware (iPad already in DFU) to ssh. The computer flow of chapter 7 took 193 s for the same.

The firmware sends the iBSS in DFU transfers of 2048 bytes, the size the exploit's DFU descriptor
names (about 12 s). germin8 found that on T8020 only 192 bytes work; on this iPad 192, 256 and 2048
all booted. If the iBSS upload stalls on another device, build with `-DDFU_CHUNK=192` (about 51 s).
The computer flow sends 2048-byte transfers through the passthrough as well (about 14 s).

## 8.5 If it does not boot

- **m1n1 shows "Chainload failed" and the iPad restarts into iPadOS after 15 s:** no valid
  map at the block the first stage was built with, no `A12ZBOOT` volume behind it, or no `.bin` on
  it. Boot from the computer (chapter 7), check `/boot` and run `a12z-boot-map`. It rewrites the map
  and prints its block; rebuild 8.2 and 8.3 if that is not the number the stick was built with.
- **A new kernel does not come up:** hold volume down at boot and pick the previous set (untested,
  see above), or boot from the computer and remove the newest file from `/boot`. The first stage
  cannot write, so it cannot count failed boots and fall back by itself.
- **The first stage hangs:** its watchdog resets the iPad after 150 s.
- **The firmware build fails at link time:** the images do not fit 2 MB. The margin is about
  55 KB; a larger iBSS or firmware does not fit without changes.

The computer flow never depends on the boot volume as long as you boot a set with the full
`kernelcache.img4`.
