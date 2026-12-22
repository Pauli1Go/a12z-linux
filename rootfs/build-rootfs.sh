#!/bin/bash
# build-rootfs.sh: Debian 13 "trixie" arm64 root file system for the A12Z iPad
# (GNOME with gdm3 autologin on Wayland, NetworkManager, ssh), as an ext4 image.
#
#   ./build-rootfs.sh             on an arm64 host with Docker (the author used
#                                 Docker Desktop on an Apple silicon Mac)
#   ./build-rootfs.sh container   inside a privileged debian:trixie container
#                                 (called by the line above)
#
# Output: out/a12z-rootfs.ext4 (ext4, label a12z-root, shrunk to $SHRINK_TO;
# grown to the full image file on the first boot by a12z-growfs.service),
# out/packages.txt (every installed package with version), out/SHA256SUMS.
#
# Variables (defaults are the author's values, except the user name):
#   A12Z_USER       desktop user, no password, passwordless sudo   (user)
#   A12Z_DESKTOP    gnome or kde (Plasma next to GNOME, sddm)      (gnome)
#   A12Z_HOSTNAME   host name                                      (a12z)
#   A12Z_TZ         time zone                                      (Etc/UTC; the author uses Europe/Vienna)
#   A12Z_LOCALES    locales to generate, first one is LANG         (en_US.UTF-8; the author adds de_AT.UTF-8)
#   A12Z_XKBLAYOUT  console/X keyboard layout                      (us; the author uses at)
#   A12Z_WLAN_MODULE  Wi-Fi/Bluetooth module, mulanb on iPad8,10       (mulana)
#   SIZE            ext4 size while building                       (9G)
#   SHRINK_TO       size the image is shrunk to before writing     (4G; empty = no shrink)
#   CONFIGURE       1 = run configure.sh in the new root           (1)
#   A12Z_INPUTS     host directory with the optional inputs for configure.sh
#                   (mesa-g11.tar.gz, iosfw/, j417-mtfw.bin, extension zip);
#                   see docs/06-rootfs.md                          (rootfs/inputs)
#   DOCKER          docker binary                                  (docker)
#
# Differences from the author's original script: the user name is a variable
# (the author's own name was hard coded), the package list comes from
# packages.txt (the device's manually installed set), configure.sh performs the
# post-install steps the author did by hand on the device, and the shrink step
# (done by hand by the author) is part of the script.
set -euo pipefail
cd "$(dirname "$0")"

A12Z_USER=${A12Z_USER:-user}
A12Z_DESKTOP=${A12Z_DESKTOP:-gnome}
A12Z_HOSTNAME=${A12Z_HOSTNAME:-a12z}
A12Z_TZ=${A12Z_TZ:-Etc/UTC}
A12Z_LOCALES=${A12Z_LOCALES:-en_US.UTF-8}
A12Z_XKBLAYOUT=${A12Z_XKBLAYOUT:-us}
SIZE=${SIZE:-9G}
SHRINK_TO=${SHRINK_TO-4G}
CONFIGURE=${CONFIGURE:-1}
A12Z_INPUTS=${A12Z_INPUTS:-$PWD/inputs}
DOCKER=${DOCKER:-docker}

case "$A12Z_USER" in
	''|*[!a-z0-9_-]*|[!a-z_]*) echo "A12Z_USER must match [a-z_][a-z0-9_-]*" >&2; exit 1 ;;
	root) echo "A12Z_USER must not be root" >&2; exit 1 ;;
esac

PKGS=$(grep -v '^[[:space:]]*#' packages.txt | awk 'NF { print $1 }' | paste -sd, -)

if [ "${1:-}" = container ]; then
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -q
	apt-get install -y -q mmdebstrap e2fsprogs >/dev/null
	R=/build/root  # inside the container: the bind mount cannot hold device nodes/owners
	rm -rf "$R" && mkdir -p "$R"
	mmdebstrap --variant=important --components=main,non-free-firmware \
		--include="$PKGS" trixie "$R" http://deb.debian.org/debian
	echo "$A12Z_HOSTNAME" > "$R/etc/hostname"
	printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s\n' "$A12Z_HOSTNAME" > "$R/etc/hosts"

	# root is a dm-linear device over the APFS image file, set up and mounted
	# rw by the initramfs without udev: no fstab entry for /, so systemd
	# neither waits for a by-label device nor remounts it
	cat > "$R/etc/fstab" <<'FSTAB'
# / is /dev/dm-0 (dm-linear over a12z-root.img in the APFS volume "Linux"),
# mounted rw by the initramfs; deliberately no entry here
FSTAB
	mkdir -p "$R/etc/systemd/system/multi-user.target.wants"
	cat > "$R/etc/systemd/system/a12z-growfs.service" <<'GROW'
[Unit]
Description=Grow the root ext4 to the full dm-linear size (once)
ConditionPathExists=!/var/lib/a12z/grown
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'resize2fs "$(findmnt -no SOURCE /)" && mkdir -p /var/lib/a12z && touch /var/lib/a12z/grown'
[Install]
WantedBy=multi-user.target
GROW
	ln -sf ../a12z-growfs.service "$R/etc/systemd/system/multi-user.target.wants/a12z-growfs.service"

	ln -sf "/usr/share/zoneinfo/$A12Z_TZ" "$R/etc/localtime"
	: > "$R/etc/locale.gen"
	for l in $A12Z_LOCALES; do echo "$l ${l#*.}" >> "$R/etc/locale.gen"; done
	chroot "$R" locale-gen >/dev/null
	set -- $A12Z_LOCALES
	echo "LANG=$1" > "$R/etc/default/locale"
	sed -i "s/^XKBLAYOUT=.*/XKBLAYOUT=\"$A12Z_XKBLAYOUT\"/" "$R/etc/default/keyboard" || true

	# desktop user: no password (local device, USB console only), sudo without
	# password; GNOME logs in automatically
	chroot "$R" useradd -m -s /bin/bash -G sudo,video,render,input,netdev "$A12Z_USER"
	chroot "$R" passwd -d "$A12Z_USER" >/dev/null
	echo "$A12Z_USER ALL=(ALL) NOPASSWD:ALL" > "$R/etc/sudoers.d/$A12Z_USER"
	chmod 440 "$R/etc/sudoers.d/$A12Z_USER"
	mkdir -p "$R/etc/gdm3"
	cat > "$R/etc/gdm3/daemon.conf" <<GDM
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=$A12Z_USER
WaylandEnable=true
GDM
	# root shell on the USB ACM console (ttyGS0), as with the initramfs
	mkdir -p "$R/etc/systemd/system/serial-getty@ttyGS0.service.d"
	cat > "$R/etc/systemd/system/serial-getty@ttyGS0.service.d/autologin.conf" <<'GETTY'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --keep-baud 115200 %I $TERM
GETTY
	chroot "$R" systemctl enable serial-getty@ttyGS0.service >/dev/null 2>&1 || true
	chroot "$R" passwd -l root >/dev/null
	# ssh only with keys; no keys yet
	sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' "$R/etc/ssh/sshd_config"
	rm -f "$R"/etc/ssh/ssh_host_*
	# host keys are generated on first boot instead
	cat > "$R/etc/systemd/system/a12z-sshkeys.service" <<'KEYS'
[Unit]
Description=Generate ssh host keys on first boot
Before=ssh.service
ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key
[Service]
Type=oneshot
ExecStart=/usr/bin/ssh-keygen -A
[Install]
WantedBy=multi-user.target
KEYS
	chroot "$R" systemctl enable a12z-sshkeys.service >/dev/null
	chroot "$R" systemctl set-default graphical.target >/dev/null
	echo 'fastfetch' >> "$R/home/$A12Z_USER/.bashrc"

	if [ "$CONFIGURE" = 1 ]; then
		# configure.sh runs inside the new root; it needs /dev, /proc, /sys
		# and name resolution (it downloads the VA-API driver source)
		T=$R/tmp/a12z-rootfs
		mkdir -p "$T"
		cp -a configure.sh packages-kde.txt overlay src "$T/"
		if [ -d /inputs ]; then cp -a /inputs "$T/inputs"; fi
		if [ -e "$R/etc/resolv.conf" ] || [ -L "$R/etc/resolv.conf" ]; then
			mv "$R/etc/resolv.conf" "$R/etc/resolv.conf.orig"
		fi
		cp /etc/resolv.conf "$R/etc/resolv.conf"
		for m in dev dev/pts proc sys; do mount --bind "/$m" "$R/$m"; done
		cleanup() {
			for m in sys proc dev/pts dev; do umount "$R/$m" 2>/dev/null || true; done
		}
		trap cleanup EXIT
		chroot "$R" env A12Z_USER="$A12Z_USER" A12Z_DESKTOP="$A12Z_DESKTOP" A12Z_INPUTS=/tmp/a12z-rootfs/inputs \
			A12Z_WLAN_MODULE="${A12Z_WLAN_MODULE:-mulana}" A12Z_MODE=image /bin/bash /tmp/a12z-rootfs/configure.sh
		cleanup
		trap - EXIT
		rm -f "$R/etc/resolv.conf"
		if [ -e "$R/etc/resolv.conf.orig" ] || [ -L "$R/etc/resolv.conf.orig" ]; then
			mv "$R/etc/resolv.conf.orig" "$R/etc/resolv.conf"
		fi
		rm -rf "$T"
	fi

	chroot "$R" dpkg-query -W -f '${Package} ${Version}\n' > /work/out/packages.txt
	chroot "$R" apt-get clean
	rm -rf "$R"/var/lib/apt/lists/*
	du -sh "$R"
	rm -f /work/out/a12z-rootfs.ext4
	mkfs.ext4 -q -L a12z-root -d "$R" /work/out/a12z-rootfs.ext4 "$SIZE"
	e2fsck -fn /work/out/a12z-rootfs.ext4 | tail -2
	if [ -n "$SHRINK_TO" ]; then
		# the author did this by hand before writing the image:
		# a smaller image means less to copy over USB at ~11 MB/s
		e2fsck -fy /work/out/a12z-rootfs.ext4 >/dev/null
		resize2fs /work/out/a12z-rootfs.ext4 "$SHRINK_TO"
		truncate -s "$SHRINK_TO" /work/out/a12z-rootfs.ext4
		e2fsck -fn /work/out/a12z-rootfs.ext4 | tail -1
	fi
	rm -rf "$R"
	exit 0
fi

mkdir -p out
INPUT_MOUNT=()
if [ -d "$A12Z_INPUTS" ]; then INPUT_MOUNT=(-v "$A12Z_INPUTS":/inputs:ro); fi
"$DOCKER" run --rm --privileged \
	-e SIZE="$SIZE" -e SHRINK_TO="$SHRINK_TO" -e CONFIGURE="$CONFIGURE" \
	-e A12Z_USER="$A12Z_USER" -e A12Z_DESKTOP="$A12Z_DESKTOP" -e A12Z_HOSTNAME="$A12Z_HOSTNAME" -e A12Z_TZ="$A12Z_TZ" \
	-e A12Z_WLAN_MODULE="${A12Z_WLAN_MODULE:-mulana}" -e A12Z_LOCALES="$A12Z_LOCALES" -e A12Z_XKBLAYOUT="$A12Z_XKBLAYOUT" \
	${INPUT_MOUNT[@]+"${INPUT_MOUNT[@]}"} -v "$PWD":/work -w /work debian:trixie ./build-rootfs.sh container
ls -ls out/
if command -v shasum >/dev/null; then
	shasum -a 256 out/a12z-rootfs.ext4 > out/SHA256SUMS
else
	sha256sum out/a12z-rootfs.ext4 > out/SHA256SUMS
fi
