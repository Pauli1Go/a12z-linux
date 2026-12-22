#!/usr/bin/env bash
# pack.sh: pack the boot set that the tethered boot sends to iBoot.
#
#   container stage (a12z-builder): device tree -> t8027-j417.dtb, initramfs
#                                   (build-initramfs.sh)
#   host stage (ipsw, python3):     patched iBSS, devicetree.img4,
#                                   trustcache.img4 (once), kernelcache.img4
#
# kernelcache.img4 = IMG4 (type rkrn, lzss, monitor stub as --extra, filler
# manifest 0x8015.im4m) of: m1n1-idevice.macho + "chosen.bootargs=..." line +
# DTB + Image.gz + initramfs.gz.
#
# For the boot from the NVMe (docs/08-stick.md) it also writes:
#   stage2.bin               m1n1.bin + the same payload: the file that goes on the
#                            iPad's boot volume (a12z-kernel-install)
#   kernelcache-stage1.img4  only with A12Z_BOOT_LBA: a small m1n1 that loads the
#                            newest stage 2 from that boot volume. Its payload is
#                            an LZSS container with literals only (lzss-literal.py),
#                            which iBoot unpacks as usual and xz packs well for
#                            the board's flash.
#
# Output: out/boot/$BOOTSET/{iBSS.patched.raw,devicetree.img4,trustcache.img4,
#         kernelcache.img4,stage2.bin,BOOTARGS.txt,SHA256SUMS,BUILDINFO.txt}
#
# Variables:
#   BOOTSET         name of the boot set directory (default: a12z)
#   IBSS_IM4P       iBSS.j417.RELEASE.im4p from iPadOS 18.6.2 (22G100); needed
#                   only when neither out/boot/common/iBSS.patched.raw nor
#                   $FW_DIR/out/iBSS.patched.raw (fetch-firmware.sh) exists
#   DT_IM4P         DeviceTree.j417ap.im4p (24B156 or 22G100, both boot); needed
#                   only until out/boot/common/devicetree.img4 exists
#   A12Z_BOOT_MAP   4 KiB block of the boot volume's map on the iPad's NVMe, as
#                   printed by a12z-boot-setup there; device-bound
#   A12Z_BOOT_LBA   older form without a map: 4 KiB block of the boot volume on the iPad's NVMe, as printed by
#                   a12z-boot-setup there (/etc/a12z-boot.lba); device-bound
#   BOOTARGS        replaces the default kernel command line below
#   SPEAKERS=1      append snd_soc_j417.unsafe_speakers=1 (default: off, see
#                   docs/04-building.md: the driver has no speaker protection)
#   EXTRA_BOOTARGS  appended to the command line, e.g. for one debug boot
#   DTS_DEFS        cpp options for the device tree, e.g. -DA12Z_NO_AOP (sensors
#                   through Linux's own bus drivers instead of the AOP firmware)
#   FW_DIR          firmware/root map directory for the initramfs (default ./fw)
#   IPSW            ipsw binary (default: ipsw)   PYTHON  (default: python3)
set -euo pipefail
. "$(dirname "$0")/env.sh"

W=$OUT_DIR/boot/work
C=$OUT_DIR/boot/common
BA=$BUILD_DIR/badapple
IM4M=$BUILD_DIR/hoolock-docs/binaries/im4m/0x8015.im4m

if [ "${1:-}" = dtb ]; then
	in_container || die "the dtb stage runs inside a12z-builder"
	mkdir -p "$W"
	# shellcheck disable=SC2086  # DTS_DEFS is a list of -D options
	cpp -nostdinc -I"$BA/include" -I"$REPO/dts" -undef -D__DTS__ ${DTS_DEFS:-} -x assembler-with-cpp \
		"$REPO/dts/t8027-j417.dts" -o "$W/t8027-j417.dts.pp"
	dtc -I dts -O dtb -o "$W/t8027-j417.dtb" "$W/t8027-j417.dts.pp"
	exit 0
fi

DEFAULT_BOOTARGS="earlycon console=tty0 ignore_loglevel panic=0 clk_ignore_unused agx.autostart=1 agx.stop_before_init=0 agx.init_every=0 agx.pipeline=2 agx.ktrace=0 agx.cached=63 agx.rn_blocks=512"
BOOTARGS=${BOOTARGS:-$DEFAULT_BOOTARGS}
[ "${SPEAKERS:-0}" = 1 ] && BOOTARGS="$BOOTARGS snd_soc_j417.unsafe_speakers=1"
[ -n "${EXTRA_BOOTARGS:-}" ] && BOOTARGS="$BOOTARGS $EXTRA_BOOTARGS"
BOOTSET=${BOOTSET:-a12z}
IPSW=${IPSW:-ipsw}
PYTHON=${PYTHON:-python3}
S=$OUT_DIR/boot/$BOOTSET

command -v "$IPSW" >/dev/null || die "ipsw (github.com/blacktop/ipsw) is required on the host"
command -v "$PYTHON" >/dev/null || die "$PYTHON is required on the host"
for f in "$OUT_DIR/kernel/Image.gz" "$OUT_DIR/m1n1/m1n1-idevice.macho" "$OUT_DIR/m1n1/m1n1.bin" "$OUT_DIR/m1n1/monitor-stub.macho" "$IM4M" \
	"$BA/tools/iboot-image4-patch.py"; do
	[ -f "$f" ] || die "missing $f (run deps.sh, build-kernel.sh and build-m1n1.sh first)"
done

# container stage
mkdir -p "$W" "$C" "$S"
"$DOCKER" run --rm --platform "$PLATFORM" -e A12Z_IN_CONTAINER=1 -e DTS_DEFS="${DTS_DEFS:-}" -v "$REPO":/work -w /work \
	"$BUILDER_IMAGE" /work/scripts/build/pack.sh dtb
"$(dirname "$0")/build-initramfs.sh"
DTB=$W/t8027-j417.dtb
INITRAMFS=$OUT_DIR/initramfs/initramfs.gz

# one-time images: patched iBSS, device tree, empty trust cache
# scripts/fetch-firmware.sh leaves the patched iBSS and the device tree here
FW=${FW_DIR:-$REPO/fw}
[ -f "$C/iBSS.patched.raw" ] || [ ! -f "$FW/out/iBSS.patched.raw" ] || cp "$FW/out/iBSS.patched.raw" "$C/iBSS.patched.raw"
: "${DT_IM4P:=$FW/24B156__iPad8,9/Firmware/all_flash/DeviceTree.j417ap.im4p}"
if [ ! -f "$C/iBSS.patched.raw" ]; then
	[ -n "${IBSS_IM4P:-}" ] && [ -f "$IBSS_IM4P" ] || die "set IBSS_IM4P to iBSS.j417.RELEASE.im4p of iPadOS 18.6.2 (22G100)"
	"$IPSW" img4 im4p extract -o "$C/iBSS.raw" "$IBSS_IM4P"
	"$PYTHON" "$BA/tools/iboot-image4-patch.py" "$C/iBSS.raw" "$C/iBSS.patched.raw"
fi
if [ ! -f "$C/devicetree.img4" ]; then
	[ -n "${DT_IM4P:-}" ] && [ -f "$DT_IM4P" ] || die "set DT_IM4P to DeviceTree.j417ap.im4p (iPadOS 27.2.1 24B156 or 18.6.2 22G100)"
	"$IPSW" img4 im4p extract -o "$C/DeviceTree.j417ap.bin" "$DT_IM4P"
	"$IPSW" img4 create --input "$C/DeviceTree.j417ap.bin" --type rdtr --im4m "$IM4M" --output "$C/devicetree.img4"
fi
if [ ! -f "$C/trustcache.img4" ]; then
	printf '\x01\x00\x00\x00\x6e\x17\x68\x17\x88\x2d\x44\x40\x83\xb6\xf3\x22\x06\xbc\x4f\x17\x00\x00\x00\x00' > "$C/empty_trustcache.bin"
	"$IPSW" img4 create --input "$C/empty_trustcache.bin" --type rtsc --im4m "$IM4M" --output "$C/trustcache.img4"
fi

# kernelcache. iBoot rejects an upload whose size is a multiple of the USB
# packet size (64 bytes, "Kernelcache image not valid"); a trailing blank in
# the bootargs changes the size, so pack again until it is not.
kernelcache() {
	{ cat "$OUT_DIR/m1n1/m1n1-idevice.macho"; echo "chosen.bootargs=$BOOTARGS"; \
	  cat "$DTB" "$OUT_DIR/kernel/Image.gz" "$INITRAMFS"; } > "$W/m1n1-linux.macho"
	rm -f "$W/kernelcache.img4"
	"$IPSW" img4 create --input "$W/m1n1-linux.macho" --type rkrn --compress lzss \
		--extra "$OUT_DIR/m1n1/monitor-stub.macho" --im4m "$IM4M" --output "$W/kernelcache.img4"
}
kernelcache
tries=0
while [ $(( $(wc -c < "$W/kernelcache.img4") % 64 )) = 0 ]; do
	tries=$((tries + 1))
	[ $tries -le 16 ] || die "kernelcache size stays a multiple of 64"
	echo "kernelcache size is a multiple of 64, packing again with a trailing blank in the bootargs"
	BOOTARGS="$BOOTARGS "
	kernelcache
done

# stage 2 for the boot volume: chainloading jumps to the raw m1n1, not the Mach-O
{ cat "$OUT_DIR/m1n1/m1n1.bin"; echo "chosen.bootargs=$BOOTARGS"; \
  cat "$DTB" "$OUT_DIR/kernel/Image.gz" "$INITRAMFS"; } > "$S/stage2.bin"
# stage 1 for the stick or for the computer, if the block of the boot volume is known
rm -f "$S/kernelcache-stage1.img4"
if [ -n "${A12Z_BOOT_MAP:-}${A12Z_BOOT_LBA:-}" ]; then
	case ${A12Z_BOOT_MAP:-}${A12Z_BOOT_LBA:-} in *[!0-9]*) die "A12Z_BOOT_MAP must be a block number" ;; esac
	[ -z "${A12Z_BOOT_MAP:-}" ] && VOLUME=a12z:$A12Z_BOOT_LBA || VOLUME=a12zmap:$A12Z_BOOT_MAP
	{ cat "$OUT_DIR/m1n1/m1n1-idevice.macho"; echo "chainload=$VOLUME;*"; } > "$W/m1n1-stage1.macho"
	stage1() {
		"$PYTHON" "$(dirname "$0")/lzss-literal.py" "$W/m1n1-stage1.macho" "$OUT_DIR/m1n1/monitor-stub.macho" "$W/stage1.complzss"
		rm -f "$S/kernelcache-stage1.img4"
		"$IPSW" img4 create --input "$W/stage1.complzss" --type rkrn --im4m "$IM4M" --output "$S/kernelcache-stage1.img4"
	}
	stage1
	# same rule as above: not a multiple of 64 bytes. A blank line behind the
	# variable changes the size and is no variable to m1n1.
	tries=0
	while [ $(( $(wc -c < "$S/kernelcache-stage1.img4") % 64 )) = 0 ]; do
		tries=$((tries + 1))
		[ $tries -le 16 ] || die "stage 1 size stays a multiple of 64"
		printf '\n' >> "$W/m1n1-stage1.macho"
		stage1
	done
fi

cp "$C/iBSS.patched.raw" "$C/devicetree.img4" "$C/trustcache.img4" "$W/kernelcache.img4" "$S/"
echo "$BOOTARGS" > "$S/BOOTARGS.txt"
(cd "$S" && sha256 devicetree.img4 iBSS.patched.raw kernelcache.img4 trustcache.img4 stage2.bin \
	$([ -f kernelcache-stage1.img4 ] && echo kernelcache-stage1.img4) > SHA256SUMS)

# what went into this set
{
	echo "boot set:        $BOOTSET"
	echo "built:           $(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "bootargs:        '$BOOTARGS'"
	echo "linux base:      $(base_field "$REPO/linux/BASE" commit)"
	echo "linux patches:   $(cat "$OUT_DIR/kernel/patch-stack.sha256" 2>/dev/null || echo unknown)"
	echo "kernel.version:  $(cat "$OUT_DIR/kernel/kernel.version" 2>/dev/null || echo unknown)"
	echo "m1n1 base:       $(cat "$OUT_DIR/m1n1/m1n1.base" 2>/dev/null || echo unknown)"
	echo "m1n1 patches:    $(cat "$OUT_DIR/m1n1/patch-stack.sha256" 2>/dev/null || echo unknown)"
	echo "badapple:        $BADAPPLE_REV"
	echo "hoolock-docs:    $HOOLOCK_DOCS_REV"
	echo "linux-apfs-rw:   $APFS_REV"
	echo "ipsw:            $("$IPSW" version 2>/dev/null | head -n 1 || echo unknown)"
	echo
	echo "components (sha256):"
	sha256 "$OUT_DIR/m1n1/m1n1-idevice.macho" "$OUT_DIR/m1n1/monitor-stub.macho" "$DTB" \
		"$OUT_DIR/kernel/Image.gz" "$OUT_DIR/kernel/kernel.config" "$INITRAMFS" "$W/m1n1-linux.macho" |
		sed "s|$REPO/||"
	echo
	echo "initramfs contents (sha256):"
	cat "$OUT_DIR/initramfs/CONTENTS.txt"
} > "$S/BUILDINFO.txt"

log "boot set $S"
cat "$S/BOOTARGS.txt" "$S/SHA256SUMS"
