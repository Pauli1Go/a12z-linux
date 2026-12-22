#!/bin/bash
# mkextents.sh <extents.raw> <rootfs.ext4> <store> <out> : write the extent
# file the initramfs reads (/etc/a12z-root.extents, see initramfs/a12z-dmlinear.c).
#
#   <extents.raw>  output of mkextentfile ("ext <file_off> <len> <dev_off>" lines)
#   <rootfs.ext4>  the ext4 image that was written into the image file; its
#                  UUID becomes the "ext4" line
#   <store>        size in bytes of the APFS physical store the extents are
#                  relative to (the iPadOS APFS partition as macOS saw it), or
#                  "auto" to ask diskutil for the store of the mounted volume
#   <out>          the file to write (device-bound: keep private)
#
# The block count is left out of the "ext4" line on purpose: the file system
# is grown to the whole image on the first boot (a12z-growfs.service).
set -euo pipefail
cd "$(dirname "$0")"
. ./config.sh
[ $# = 4 ] || die "usage: $0 <extents.raw> <rootfs.ext4> <store bytes|auto> <out>"
RAW=$1; EXT4=$2; STORE=$3; OUT=$4
[ -f "$RAW" ] || die "no $RAW"
[ -f "$EXT4" ] || die "no $EXT4"

# ext4 superblock at byte 1024: magic 0xEF53 at +0x38, s_uuid at +0x68
magic=$(xxd -s 1080 -l 2 -p "$EXT4")
[ "$magic" = 53ef ] || die "$EXT4 is not an ext4 image (magic $magic)"
u=$(xxd -s 1128 -l 16 -p "$EXT4")
uuid="${u:0:8}-${u:8:4}-${u:12:4}-${u:16:4}-${u:20:12}"

if [ "$STORE" = auto ]; then
	need_macos
	# derived, not run by the author: the store of the mounted volume and its size
	pstore=$(diskutil info -plist "$MNT" | plutil -extract APFSPhysicalStores.0.APFSPhysicalStore raw -o - -)
	STORE=$(diskutil info -plist "$pstore" | plutil -extract TotalSize raw -o - -)
	echo "physical store $pstore: $STORE bytes (compare with: diskutil info $pstore)"
fi
case "$STORE" in ''|*[!0-9]*) die "store size '$STORE' is not a number" ;; esac

# sanity: extents in file order without gaps, all inside the store
awk -v store="$STORE" '
	$1 == "ext" {
		if ($2 != next_off) { print "gap or disorder at file offset " $2 > "/dev/stderr"; bad = 1 }
		if (($2 % 4096) || ($3 % 4096) || ($4 % 4096)) { print "unaligned extent at " $2 > "/dev/stderr"; bad = 1 }
		if ($4 + $3 > store) { print "extent at " $2 " ends past the store" > "/dev/stderr"; bad = 1 }
		next_off = $2 + $3; n++
	}
	END {
		if (n == 0) { print "no extents" > "/dev/stderr"; bad = 1 }
		printf "%d extents, %.0f bytes mapped\n", n, next_off
		exit bad
	}' next_off=0 "$RAW"
mapped=$(awk '$1 == "ext" { s = $2 + $3 } END { printf "%.0f", s }' "$RAW")
size=$(stat -c %s "$EXT4" 2>/dev/null || stat -f %z "$EXT4")	# GNU first: its -f prints file system status
[ "$size" -le "$mapped" ] || die "the ext4 image ($size B) is larger than the mapped file ($mapped B)"

{
	echo "# a12z-root.extents for initramfs/a12z-dmlinear, made $(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "# DEVICE-BOUND: physical offsets on one iPad. Never publish or commit."
	echo "store $STORE"
	echo "ext4 $uuid"
	grep '^ext ' "$RAW"
} > "$OUT"
echo "wrote $OUT (store $STORE, ext4 $uuid)"
