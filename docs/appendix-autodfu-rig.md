# Appendix: the author's automated AutoDFU rig (optional)

This is the rig every one of the author's boots went through. It adds a small discrete USB-PD
front end to the same Waveshare RP2350-USB-A board, so that the board itself can put the iPad into DFU
with Apple's USB-PD vendor message (the "AutoDFU" VDM). Together with a watchdog reboot from Linux and
host scripts that re-flash the board per attempt, a complete reboot into Linux needs no hand on the
iPad. You do not need any of this for the simple flow in [07-booting.md](07-booting.md).

Since 2026-12-14 one firmware can do all of it: the stick mode of `usbliter8-t8027` built with
`-DUSBLITER8_STICK_PD=1` contains the AutoDFU sequence, the exploit and the boot images, and the
computer is only needed to load it ([08-stick.md](08-stick.md)). It sends the AutoDFU request on
every start of the board. The two-firmware flow below is the older one and still works; it is the
one to use while the boot volume on the iPad does not exist yet.

Two RP2350 firmwares are used alternately on the one board:

1. **AutoDFU wrapper** (`a12z-autodfu` repository, `rp2350_pd.uf2`): 5 V/500 mA PD contract, then the
   Apple VDM over SOP''_Debug that puts the iPad into DFU (`05ac:1227`).
2. **Passthrough exploit firmware** (`usbliter8-t8027`, see [03-firmware.md](03-firmware.md)): exploit,
   then proxy, as in the simple flow.

Scripts: [`scripts/boot/autodfu/`](../scripts/boot/autodfu/) (`a12z-reboot.sh`, `runboot.sh`,
`wdtcmd.txt`), plus the shared `scripts/boot/hold-gfx-sio.sh` and `acmslow.py`. They call the host runner
`tools/run448_linux_boot.py` from the `a12z-autodfu` repository.

## A.1 Bill of materials

| Part | Detail |
|---|---|
| MCU board | Waveshare RP2350-USB-A (as in [01-rig-hardware.md](01-rig-hardware.md)). |
| USB-C breakout | Generic USB-C breakout on a breadboard; its original 4.7k/5.1k Rd resistors **removed**. Any product works that brings out CC1 and CC2 separately. |
| USB-C cable | breakout <-> iPad, an ordinary USB-C cable; the length does not matter. What matters is the **orientation**: AutoDFU works in one of the two only. If no iPad is found, turn the plug at the breakout by 180 degrees. About 900 pF total on CC "iPad + cable + breadboard". |
| Rp on CC1 | **12 kOhm from 3.3 V to CC1** (advertises Type-C 1.5 A before PD). |
| CC2 | **56 kOhm from unswitched 5 V to CC2**, nothing else. CC1 and CC2 must never be connected. |
| PD receive comparator | **LM393**, powered from **5 V** (pin 8; pin 4 = GND; 2 x 47 nF in parallel across them, a single 100 nF does the same). CC1 to pin 2 (-), VREF to pin 3 (+), output pin 1 to GPIO6 with a **10 kOhm pull-up to 3.3 V** (not to 5 V, GPIO6 sits on this node). The second comparator (pins 5-7) is not used. |
| VREF divider | 3.3 V -> **120 kOhm** -> LM393 pin 3 -> **12 kOhm** -> GND: 300 mV nominal, 304 mV measured. Works, do not change it. |
| PD transmit switch | **2N7000**: gate directly on GPIO8 (no series resistor) with **100 kOhm to GND**, drain to CC1, source to GND. GPIO8 high pulls CC low. An earlier version used a BC546 with a 10 kOhm base resistor; it switched off too slowly for the 300 kbit/s signal and no PD contract was reached with it. The wrapper README and source comment still show that old version. |
| CC boost (TX edge assist) | Emitter follower: GPIO7 -> 10k -> BC546 base, base 12k to GND (10k works too), collector 3.3 V, emitter -> **220 Ohm** -> CC (100-470 Ohm allowed), **no capacitor**. GPIO7 is high only while transmitting, high-impedance otherwise. |
| CC ADC | CC1 -> 100k -> GPIO26/ADC0 -> 100k -> GND (divider by 2). |
| VBUS switch | High-side P-MOSFET **IRLIB9343**: source to 5 V, drain to USB-C VBUS, gate to 5 V through **120 kOhm**. A second **2N7000** pulls that gate low: GPIO10 -> 100 Ohm -> 2N7000 gate, drain to the IRLIB9343 gate, source to GND, and **120 kOhm from its gate to GND** so that VBUS stays off while GPIO10 is floating. GPIO10 high = VBUS on. |
| VBUS capacitor | **10 uF** electrolytic at the breakout, on the switched VBUS (behind the IRLIB9343, not on the 5 V rail), to GND (mind the polarity: minus to GND). |
| 5 V supply | The board's own 5 V pin, fed by the computer through the board's USB-C port. No separate supply. It feeds the VBUS switch, the LM393 and the CC2 pull-up. The author's notes rate the source at up to 3 A, the wiring of the rig at less. |
| D+/D- | A cut USB-A cable: the plug sits in the Waveshare USB-A port, its green (D+) and white (D-) wires are soldered to the D+ and D- pads of the breakout, its ground to GND. No series resistors. The **red 5 V wire is not connected** (treat it as live and insulate its end); the iPad gets 5 V only through the VBUS switch. |

### Pin table (RP2350A)

| GPIO | Function | Used by |
|---|---|---|
| 6 | PD_RX, LM393 output (sampled by PIO1 SM2 at 8 MHz) | wrapper |
| 7 | CC boost enable (emitter follower), high-Z when idle | wrapper (passthrough sets it to input) |
| 8 | PD_TX (pulls CC low) | wrapper (passthrough drives it low) |
| 10 | VBUS enable (100 Ohm -> 2N7000 gate) | wrapper switches it; passthrough holds it high |
| 12 | PIO-USB D+ (iPad side, via the USB-A port) | wrapper (PIO0, core1), passthrough |
| 13 | PIO-USB D- | wrapper, passthrough |
| 16 | WS2812 status LED | wrapper, passthrough |
| 26 | ADC0, CC voltage via 100k/100k | wrapper |

### CC network

```
3.3V -- 12k -- CC1 (active AutoDFU orientation)
                |
                +--> LM393 pin 2 (-)
                +--> 2N7000 drain   (gate = GPIO8 and 100k to GND, source = GND)
                +--220R-- BC546 emitter
                +--100k-- GPIO26 --100k-- GND

5V (unswitched) -- 56k -- CC2
```

Emitter follower (CC boost):

```
GPIO7 --10k--+-- BC546 base         3.3V -- BC546 collector
             |                      BC546 emitter --220R-- CC1
            12k
             |
            GND
```

Comparator:

```
3.3V --120k--+--12k-- GND           LM393 pin 8 -- 5V    (2 x 47 nF to pin 4)
             |                      LM393 pin 4 -- GND
        LM393 pin 3 (+)             LM393 pin 1 --+-- GPIO6
                                                  +--10k-- 3.3V
```

VBUS switch:

```
5V --+------------- IRLIB9343 source
     |
    120k
     |
     +------------- IRLIB9343 gate
     |
     +------------- 2N7000 drain    (source = GND)

GPIO10 --100R--+-- 2N7000 gate
               |
              120k
               |
              GND

IRLIB9343 drain --+-- USB-C VBUS
                  +--10uF-- GND
```

Pinouts, flat side of the TO-92 case towards you, leads down, left to right: 2N7000 = S G D,
BC546 = C B E.

### Rules learned on this rig

- **Plug orientation**: AutoDFU/PD only works with the iPad on the CC1 side. In the other orientation
  only the default-current attach through CC2's 56k works. Symptom: CC1 constant about 3.05 V and no
  sink found (wrapper `status`, "CC estimate"); fix: turn the USB-C plug at the breakout by 180 degrees.
  Wrapper test: `cc` reads about 0.5 V attached, about 1.5 V on the wrong side.
- **D+/D- swapped** gives a permanent SE1 (board D+ pull-up plus the iPad's pull-up on the wrong line).
- **No current limit**: the wrapper offers exactly one PDO, 5 V / 500 mA, but the hardware does not
  limit current. Under Linux the passthrough speaks no PD, the iPad sees only Rp 12k and draws about
  465-505 mA; the battery drains on the rig. Higher PD offers (900-1600 mA) give a contract but then the
  iPad takes no current at all.
- **VBUS under load**: at least 4.75 V should reach the iPad. The rig once showed 4.5 V at about 2 W; the
  cause was too much resistance in the VBUS path. Keep it short and avoid thin jumper wires.
- **GND**: PD/VDM fine but no EP0 answer on PIO-USB -> check GND and connectors.
- **Upstream risk** (usbliter8 README): an unresolved double initialisation of the iPad's USB-C
  controller (ACE) after ROM re-entry may disturb later USB/VDM traffic. No permanent effect observed.

## A.2 Building and flashing the AutoDFU wrapper

Source: the `a12z-autodfu` repository (Pico SDK project; board, build type and pins are fixed in its
`CMakeLists.txt`: `waveshare_rp2350_usb_a`, MinSizeRel, `PIO_USB_DP_PIN_DEFAULT=12`).

```sh
export PICO_SDK_PATH=$HOME/pico-sdk                     # Pico SDK 2.2.0
export PICO_TOOLCHAIN_PATH=<full ARM GNU toolchain>/arm-none-eabi
cd a12z-autodfu
cmake -B build -G Ninja
cmake --build build                                      # -> build/rp2350_pd.uf2
```

If the host tool `pioasm` fails on a fresh macOS because of missing libc++ headers, build only that once
with `CPLUS_INCLUDE_PATH=/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/c++/v1 cmake
--build build --target pioasmBuild`, then build again without the variable. Toolchain notes are in
[03-firmware.md](03-firmware.md).

**Reproducibility caveat:** the author's scripts flash a historical wrapper image
(SHA-256 `c404ec91b0ad4838933a93974337fe1e0f25d1dbc437c9fe4742c7ac4c6735c6`, built 2026-08-30). No
current build reproduces this hash and the source has changed since (for example the `pdoffer` command). The boot flow uses only the PD/AutoDFU commands `safe`, `status`, `dfutry mon=0` and
`usbdetect`. A wrapper built from today's source has not been used for a boot.

First flash: hold BOOTSEL while plugging the board in, then `picotool load -v -x build/rp2350_pd.uf2`
(or copy the UF2 to the `RP2350` volume). Afterwards the host runner switches firmwares itself.

Wrapper console (USB CDC, VID:PID `2e8a:0009`, 115200): on start it prints
`Startup safety state: VBUS OFF, PD_TX released.` and `PIO PD PHY: READY`. `safe` (or `pd stop`) releases
PD_TX and switches VBUS off at any time.

## A.3 Automated boot

Configure `scripts/boot/config.env` (including the `AUTODFU_DIR`, `WRAPPER_UF2`, `PT_UF2` block), then:

```sh
# first boot, or iPad not in Linux:
BOOTDIR=<bootset-name> scripts/boot/autodfu/runboot.sh RUN1 ~/a12z-logs/RUN1
# reboot out of a running Linux and boot again:
scripts/boot/autodfu/a12z-reboot.sh RUN2 ~/a12z-logs/RUN2 <bootset-name>
```

`HOLDCMD` is empty by default: the kernel loads the GPU and SIO firmware. Set
`HOLDCMD=scripts/boot/hold-gfx-sio.sh` to have iBoot load them (the author booted that way until
2026-12-14). What one try
does (`run448_linux_boot.py --autodfu --bootx-at 23:59:59 --pwned-timeout 120 --watch-seconds 200`):

1. BOOTSEL: if `picotool info` sees a BOOTSEL device, done; else vendor request `0x40/0x48/0x3838/0x3838`
   to `2e8a:4747` or any `05ac:12xx` the passthrough shows; else `picotool reboot -f -u` (up to 5 tries).
2. `picotool load -v -x` wrapper UF2, wait 3 s, open the CDC port found by `2e8a:0009` (exactly one
   allowed), `safe`.
3. AutoDFU for up to 240 s: `safe`, poll `status` until "CC estimate" < 2.0 V (sink present),
   `dfutry mon=0` (PD contract + VDM header `0x316F`, VDOs `0x05AC8012 0x00000106 0x80010000` over
   SOP''_Debug), then `usbdetect` must print `Apple DFU erkannt`. On `ABORT:` or no DFU: `safe`, 5 s, again.
4. BOOTSEL again, `picotool load` the passthrough UF2, which exploits the DFU device at once.
5. Wait 120 s for `05ac:1227` with `PWND:[` (then 4 s settle and re-find); `2e8a:4747` = exploit failed,
   its ring log is read, the try ends with `status_device`.
6. iBSS, recovery, devicetree, trustcache, kernelcache exactly as in [07-booting.md](07-booting.md), then
   `bootx_hold`. `runboot.sh` kills the runner (so the passthrough stays on the board), runs HOLDCMD and
   `irecovery -c bootx`.
7. Up to 4 tries; each failed try starts again with AutoDFU. After 4 failures: `A12Z_DOWN`.

`a12z-reboot.sh` first arms the iPad's watchdog from Linux (over ssh with the Python one-liner in
`wdtcmd.txt`, or over the USB ACM console with `devmem` if the initramfs has no Python): `/dev/mem` at
`0x23d2b0000`, write `0x1c=0`, read COUNT at `0x10`, write the alarm `0x14 = COUNT + 0x100000`, write
`0x1c=4` (about 44 ms at 24 MHz). It then waits up to 60 s for `2e8a:4747`, runs `runboot.sh`, and polls ssh
every 2 s (90 times); from the 30th poll on every 10th poll asks the ACM console whether it is the
initramfs (`A12Z_UP initramfs`, exit 3). Only a live Linux can be left by watchdog: a crashed Linux with
`panic=0` stays hung, and without ssh or ACM the script goes straight to AutoDFU.

### Timing and success rate (author's logs)

- Typical good try: AutoDFU done at about 22-25 s, passthrough loaded +3 s, PWND +5 s
  (about 30 s), iBSS upload 51 s (14 s since 2026-12-14 with 2048-byte transfers), recovery +4 s, devicetree/trustcache about 2 s, kernelcache (14.5 MB)
  about 57 s, `bootx_hold` at about 150 s; HOLDCMD adds about 1 minute. About 5 minutes from start to ssh.
  A failed exploit shows the status device at about 64 s; every failed try costs 3-4 minutes more.
- An early series of 28 reboots: 18 first try, 4 second, 5 third, 1 failed four times; about 60 % per try.
- 78 later run logs: 53 first try, 13 second, 4 third, 5 fourth, 3 failed all four, 1 without
  result; about 61 % per try. Failure reasons: 34x `status_device` (exploit failed, "cannot re-discover"),
  7x `RebootFreeDfuError` (AutoDFU not verified in 240 s), 7x `RuntimeError('RP2350 ...` (BOOTSEL/port not
  reached). The root cause of the exploit failures has not been investigated.

### Recovery rules specific to this rig

- After a failed exploit, just run AutoDFU again (the scripts do it up to 4 times): a fresh VDM AutoDFU
  from the hung DFU gives a usable new DFU; no force restart.
- VBUS recovery (about 60 s VBUS on / 10 s off via the wrapper) reliably helped after probe errors; prefer
  it to a manual reboot.
- VDM action `0x105` (reboot) from a hung DFU did not work (0/5).
- Never flash the passthrough while the iPad hangs or is off the bus: a freshly started passthrough stays
  invisible to the computer until an iPad answers, and then the board cannot be reached.
  BOOTSEL from a running passthrough works only while it shows `05ac:12xx` or `2e8a:4747`.
- If the passthrough board is unreachable, it falls back to BOOTSEL by itself after 420 s without an iPad.
- The safe end state of a hardware session is: wrapper flashed, `safe`, GPIO10 low, no PD contract. After a
  successful boot the passthrough deliberately stays on the board and keeps VBUS on.
- The runner's Python modules hard-code `/opt/homebrew/bin/irecovery` and `/opt/homebrew/bin/picotool`;
  edit them on other hosts.
