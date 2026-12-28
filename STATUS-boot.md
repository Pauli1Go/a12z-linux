# Status of the rig, firmware and boot part

State: 2026-12-12. Honest account of what in `docs/01-rig-hardware.md`, `docs/02-host-setup.md`,
`docs/03-firmware.md`, `docs/07-booting.md`, `docs/troubleshooting.md`, `docs/appendix-autodfu-rig.md`,
`scripts/fetch-firmware.sh`, `scripts/make-ticket.sh` and `scripts/boot/` has actually been run.

**The author has so far always booted through the AutoDFU rig** (USB-PD circuitry, `a12z-autodfu`
wrapper firmware, re-flashing per attempt). The primary documented flow - plain RP2350 board, DFU entered
by hand, `scripts/boot/boot.sh` - has been run **from the pwned DFU onwards** (2026-12-12: the rig entered
DFU, then `boot.sh` did everything else and Linux booted). Entering DFU by buttons and a board without
the rig's circuitry remain untested.

Legend:
- **tested** - scripted and identical in logic to the author's working flow (paths parameterised only)
- **cleaned, not run** - scripted, logic taken from the working flow, but this cleaned file was never run
- **derived, not run** - new script or procedure assembled from the sources, never run by the author
- **manual** - done by hand
- **unknown** - not documented by the author

## Steps

| Step | Status | Notes |
|---|---|---|
| Waveshare RP2350-USB-A as exploit board | tested | same board in both flows |
| Plain board, no extra circuitry, USB-A to USB-C cable to the iPad | derived, not run | the author always had the PD/CC/VBUS circuit and a USB-C breakout in between |
| iPad power from the board's USB-A port | unknown | VBUS source/current of the board's USB-A port not documented; the author's iPad got 5 V through a GPIO10-switched MOSFET |
| GPIO7/8/10 rig glue on a plain board | derived, not run | always compiled in (`USBLITER8_WRAPPER_VBUS=1` hard-coded); should be harmless with nothing connected |
| AutoDFU rig hardware (appendix) | tested, partly undocumented | VBUS MOSFET topology/part, 5 V source, LM393 reference network and pull-up, breakout product, cable, how D+/D- reach the USB-A port: not documented; PD_TX transistor documented inconsistently (BC546 vs 2N7000) |
| Building the passthrough firmware (`usbliter8-t8027`) | tested | cmake command line recorded; byte-identical reproduction of `4413db1b...` not verified (SDK commit at `~/pico-sdk` on the build machine not verified to be 2.2.0) |
| Flashing it (BOOTSEL button / `picotool load -v -x`) | manual / tested | |
| Building the AutoDFU wrapper (appendix) | cleaned, not run | the scripts flash a historical image `c404ec91...` that no current build reproduces; today's source never used for a boot |
| DFU by button sequence | derived, not run | sequence is the generally known one for Face ID iPads, not from the author's logs |
| Exploit on button-entered DFU | unknown | firmware built for the VDM-DFU memory layout (`T8027_RELAY_DFU_LAYOUT=1`); upstream says button DFU was not tested |
| Exploit, PWND detection, status device `2e8a:4747` | tested | same firmware and same detection logic (`send-ibss.py` = runner's `wait_pwned`) |
| iBSS upload by DFU (2048-byte chunks, ZLP, requests 8 and 6) | tested, 2048 not with this script | `send-ibss.py` with 192-byte chunks, run on 2026-12-12 on the author's rig after an AutoDFU: first try, booted to the desktop. 2048 bytes through the passthrough: once on 2026-12-14 with the AutoDFU runner's identical upload code, 14.5 s |
| Recovery wait, devicetree / trustcache / kernelcache via irecovery | tested | `boot.sh`, run on 2026-12-12 on the author's rig after an AutoDFU: first try, booted to the desktop |
| GPU and SIO firmware loaded by the kernel (no hold step, no ticket) | tested | 2026-12-14/15 on the author's rig (RUN542): agx and apple-sio load the Mach-Os from the initramfs, GPU firmware up, SIO protocol v10, sound card present, microphone capture through the SIO before and after s2idle; regression (60 GPU toggles, picture CRC 7/0), sleep 681 mW, glmark2 as before; the same kernel with the hold step keeps what iBoot loaded. Boot set built by the author's private flow; `fetch-firmware.sh`'s new conversion checked against the real im4p files, the cleaned `pack.sh` with them not run |
| Hold step `hold-gfx-sio.sh` (optional; ticket once, GPU, SIO), kernelcache after it | order tested, cleaned scripts not run | 2026-12-12: run with the earlier order (kernelcache, hold step, kernelcache again). 2026-12-14: the author's runner with the new order (hold step, then the kernelcache once) booted to the desktop at the first try, 59 s faster; the cleaned `boot.sh`/`runboot.sh`/`hold-gfx-sio.sh` with this order and the IMG4 cache were not run. The first-boot path through `make-ticket.sh fetch` was not run (it would send a new request to Apple) |
| `irecovery -c bootx`, ssh/initramfs polling | tested | same boot; the initramfs branch of the polling was not exercised |
| Retry after a failed exploit (manual flow) | derived, not run | force restart, DFU by hand, restart the board. The author's tested path is a fresh AutoDFU from the hung DFU without force restart (RUN480); leaving a hung DFU by force restart and re-plugging the board was not tested |
| Re-plug requirements (iPad unplugged from the computer while in DFU, board restarted with the iPad attached) | derived, not run | the order "iPad in DFU, then start the passthrough" matches the tested flow; whether the iPad stays in DFU while unplugged is unknown |
| AutoDFU runner loop `autodfu/runboot.sh` | cleaned, not run | identical logic to `runboot2.sh` (4 tries, 250 x 2 s polling, kill on `bootx_hold`, HOLDCMD, bootx); uses `PT_UF2` directly instead of copying a capture's `release/` dir |
| Watchdog reboot `autodfu/a12z-reboot.sh` | cleaned, not run | identical logic to `tools/a12z-reboot.sh`; the `wdtcmd.txt` one-liner is byte-identical |
| `fetch-firmware.sh` downloads | tested | run from scratch on 2026-12-12; every file matched the recorded SHA-256 |
| `fetch-firmware.sh` conversions | tested | same run; `iBSS.patched.raw`, DeviceTree, touch and USB3 outputs matched the author's files |
| Wi-Fi / Bluetooth firmware | manual | copied from the iPad's own system volume; renaming script not in the sources |
| TSS stub (`make-ticket.sh stub`), optional hold step only | tested | run on 2026-12-12 (78 files) |
| Ticket fetch (`idevicerestore -t`), optional hold step only | tested once (RUN495) | needs Apple to sign 24B156; idevicerestore build dependencies not recorded |
| Boot set assembly (copying iBSS/DT/trustcache into a set) | tested | `scripts/build/pack.sh` takes the fetched iBSS and DeviceTree by itself; that set was booted |
| First-stage m1n1 loading stage 2 from the boot volume (`chainload=a12z:<block>;*`) | tested | 2026-12-14, every boot since; with a real LZSS kernelcache and with the literal-only container |
| Block map for a boot volume in several pieces (m1n1 patch `0104`, `a12z-boot-map`, `chainload=a12zmap:<block>;*`) | tested once | by the contributor on an iPad8,10 with 32 pieces, 2026-12-22; not run on the author's iPad8,9 |
| m1n1 patch `0102` in a clean `deps.sh` + `build-m1n1.sh` build | cleaned, not run | the author's tree carries the same two changed files; the patch file is the diff of the fork commit |
| m1n1 patch `0103` (gfx-asc/sio on without iBoot segment ranges) | tested | applied to a fresh base checkout, `kboot.c` identical to the booted one; booted with and without the hold step |
| `pack.sh`: `stage2.bin`, `kernelcache-stage1.img4`, `lzss-literal.py` | cleaned, not run | the tested files were made with the same commands by hand; the multiple-of-64 retry for stage 1 was never needed |
| Boot volume scripts (`a12z-boot-setup`, `a12z-boot-lba`, `a12z-kernel-install`) | tested | before the block map, on the author's device; the file was created before the script existed, so the script's create branch ran only up to "exists" |
| m1n1 boot menu (volume down), fallback on an empty boot volume, watchdog after a hang | derived, not run | |
| Stick firmware with AutoDFU (`USBLITER8_STICK_PD=1`) | tested | 6 of 6 boots on the rig with 192-byte DFU transfers (109 to 113 s from board start to ssh); with the 2048-byte default 4 boots, 73 s, uploads 26.8 s; without GPU/SIO images (kernel loads that firmware, stage 2 with the RUN542 kernel) 3 of 3 boots, 65 s, uploads 20.7 s; a failed exploit is retried as before |
| Stick firmware without AutoDFU | tested twice | DFU was entered by the rig's AutoDFU firmware, not by buttons; second time (2026-12-15) without GPU/SIO images, 53 s to ssh |
| `scripts/boot/stick-images.sh` | cleaned, not run | the author copied the same six files by hand |

## Sources that disagree, and what was chosen

- **DeviceTree build**: sets up to 550 used 22G100, sets 551+ (current) use 24B156. Chosen: 24B156;
  22G100 optional (`WITH_22G100_DT=1`).
- **USB3 PHY kext origin**: `firmware/usb3-sram.py` and the install dossier say iPadOS 18.6.2 (22G100); the
  recorded commands extracted the kext (SHA-256 `cf796e75...`, the hash `usb3-sram.py` checks) from the
  24B156 kernelcache (`kernelcache.release.ipad8b`, Darwin 27.2.0). Chosen: 24B156, because the recorded
  extraction and the hash point there. The text in `usb3-sram.py` was corrected.
- **PD_TX transistor**: BC546 + 10k (README, source comment) vs 2N7000 without base resistor (HANDOFF).
  Both documented; HANDOFF is the later state.
- **ARM toolchain**: 15.2.Rel1 (author's builds) vs 15.3.rel1 (wrapper README's cask example). Documented
  15.2.Rel1 as used.
- **picotool**: 2.3.0 (project notes) vs 2.2.0 (seen on the author's second Mac).
- **Current boot set**: the dossiers name set 558 (kernel #125); the author's current notes already name
  set 560 (kernel #127). The bootargs quoted are those of 558.

## Open questions for the author

1. Run the manual flow once: plain RP2350-USB-A (or the rig with the PD parts unused), USB-A to USB-C cable,
   DFU by buttons, `scripts/boot/boot.sh`. Record: does the exploit reach PWND on button-entered DFU with
   `T8027_RELAY_DFU_LAYOUT=1`; if not, with `=0`?
2. Does the iPad stay in DFU while it is moved from the computer to the board? Does upstream's order
   (board running, then plug the iPad in) work too?
3. After a failed exploit on button DFU: does a force restart reliably leave the hung DFU, and is a board
   restart enough?
4. Does the RP2350-USB-A's USB-A port power the iPad sufficiently (voltage under load >= 4.75 V)?
5. Run the cleaned `scripts/boot/autodfu/*.sh` and `hold-gfx-sio.sh` once on the rig to confirm they behave
   like the originals.
6. Run `scripts/fetch-firmware.sh` on a clean machine to confirm the `ipsw` directory naming and the hashes.
7. Which Homebrew packages does the idevicerestore source build need?
8. Rig hardware gaps: VBUS MOSFET part/topology, 5 V source, LM393 reference network and output pull-up,
   breakout product, cable, D+/D- connection to the USB-A port, and BC546 vs 2N7000 for PD_TX.
9. Can the AutoDFU wrapper be rebuilt from the current source and still boot (the historical image
   `c404ec91...` is not reproducible)?

## Author's note on the manual DFU flow (2026-12-12)

The author regards DFU entered by the button sequence as equivalent to DFU entered through his
automated rig and decided not to test the plain-board flow separately. It therefore stays "derived, not
run by the author in this exact form" in the table above. If the exploit does not reach PWND on a plain
board, try a firmware built with `T8027_RELAY_DFU_LAYOUT=0` (see docs/03-firmware.md) and report it.
