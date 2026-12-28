#!/bin/bash
# stick-images.sh <boot set> <output directory>
# Collect the images the stick firmware keeps in its flash (docs/08-stick.md):
#   iBSS.patched.raw, devicetree.img4, trustcache.img4   from the boot set
#   kernelcache.img4   the boot set's kernelcache-stage1.img4 (pack.sh with A12Z_BOOT_MAP)
#   gfx.img4, sio.img4 only with WITH_HOLD=1: the personalised GPU and SIO firmware
#                      that hold-gfx-sio.sh built on an earlier boot ($PERSONAL_DIR).
#                      Not needed: the kernel loads both itself (no ticket).
# Then build the firmware from the usbliter8-t8027 tree with
#   -DUSBLITER8_STICK=1 -DSTICK_IMAGES=<output directory>
# The directory and the firmware built from it hold Apple's files and files bound
# to this iPad: keep them out of any repository and do not pass them on.
set -eu
. "$(dirname "$0")/common.sh"
SET=${1:?usage: stick-images.sh <boot set> <output directory>}
OUT=${2:?usage: stick-images.sh <boot set> <output directory>}
B=$IMAGES_DIR/$SET
PERSONAL_DIR=${PERSONAL_DIR:-$(dirname "$APTICKET")}
[ -s "$B/kernelcache-stage1.img4" ] || { echo "$B has no kernelcache-stage1.img4: run pack.sh with A12Z_BOOT_MAP" >&2; exit 1; }
if [ "${WITH_HOLD:-0}" = 1 ]; then
	for f in gfx-j417.img4 sio-j417.img4; do
		[ -s "$PERSONAL_DIR/$f" ] || { echo "$PERSONAL_DIR/$f is missing: boot once from the computer with hold-gfx-sio.sh" >&2; exit 1; }
	done
fi
mkdir -p "$OUT"
rm -f "$OUT/gfx.img4" "$OUT/sio.img4"
cp "$B/iBSS.patched.raw" "$B/devicetree.img4" "$B/trustcache.img4" "$OUT/"
cp "$B/kernelcache-stage1.img4" "$OUT/kernelcache.img4"
if [ "${WITH_HOLD:-0}" = 1 ]; then
	cp "$PERSONAL_DIR/gfx-j417.img4" "$OUT/gfx.img4"
	cp "$PERSONAL_DIR/sio-j417.img4" "$OUT/sio.img4"
fi
ls -l "$OUT"
echo "now build usbliter8-t8027 with -DUSBLITER8_STICK=1 -DSTICK_IMAGES=$OUT (README there)"
