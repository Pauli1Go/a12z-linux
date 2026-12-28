#!/bin/bash
# configure.sh: the post-install configuration of the A12Z Debian root, as a
# script. The author did every step below by hand on the running iPad; the
# files come from a snapshot of that device (overlay/) and the commands from
# the author's command history. This script as a whole has never been run on
# a fresh system; see STATUS-install.md.
#
# Runs as root inside the target root, in one of two modes:
#   A12Z_MODE=image   in a chroot while building the image (build-rootfs.sh
#                     does this); nothing is started, units are only enabled
#   A12Z_MODE=device  on the running iPad (sudo ./configure.sh); reboot after
# Without A12Z_MODE the mode is guessed: device if systemd is running.
#
# Variables:
#   A12Z_USER     the desktop user created by build-rootfs.sh   (user)
#   A12Z_DESKTOP  gnome or kde: the session the user is logged into (gnome).
#                 kde installs Plasma next to GNOME (packages-kde.txt), makes
#                 sddm the display manager and adds the Plasma configuration
#   A12Z_INPUTS   directory with optional inputs                (./inputs)
#                   mesa-g11.tar.gz   Mesa build from mesa/ (contains opt/mesa-g11)
#                   j417-mtfw.bin     touch firmware made by firmware/mtfw.py
#                   iosfw/            Wi-Fi/BT firmware copied from your iPad's own
#                                     system volume (layout: see docs/06-rootfs.md)
#                   adaptive-brightness@dmy3k.github.io.v34.zip   (else downloaded)
#   VA_URL, EXT_URL   override the two download locations
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
O=$HERE/overlay
A12Z_USER=${A12Z_USER:-user}
A12Z_DESKTOP=${A12Z_DESKTOP:-gnome}
A12Z_INPUTS=${A12Z_INPUTS:-$HERE/inputs}
# asahi-va-driver 2.0, the commit the author built
VA_COMMIT=60e1558f1585ebc9519843cb753e957a7cbb1373
VA_URL=${VA_URL:-https://github.com/AsahiLinux/asahi-va-driver/archive/$VA_COMMIT.tar.gz}
# Adaptive Brightness GNOME extension by dmy3k, version 34 (the author's version)
EXT_UUID=adaptive-brightness@dmy3k.github.io
EXT_ZIP_NAME=$EXT_UUID.v34.zip
EXT_URL=${EXT_URL:-https://extensions.gnome.org/extension-data/adaptive-brightnessdmy3k.github.io.v34.shell-extension.zip}

log() { echo "configure: $*"; }
warn() { echo "configure: WARNING: $*" >&2; }
die() { echo "configure: ERROR: $*" >&2; exit 1; }

if [ -z "${A12Z_MODE:-}" ]; then
	if [ -d /run/systemd/system ]; then A12Z_MODE=device; else A12Z_MODE=image; fi
fi
case "$A12Z_MODE" in image|device) ;; *) die "A12Z_MODE must be image or device" ;; esac
case "$A12Z_DESKTOP" in gnome|kde) ;; *) die "A12Z_DESKTOP must be gnome or kde" ;; esac
[ "$(id -u)" = 0 ] || die "run as root"
[ "$(uname -m)" = aarch64 ] || die "not an arm64 system"
grep -q '^VERSION_CODENAME=trixie' /etc/os-release || die "not Debian trixie"
getent passwd "$A12Z_USER" >/dev/null || die "user $A12Z_USER does not exist"
HOME_DIR=$(getent passwd "$A12Z_USER" | cut -d: -f6)
log "mode $A12Z_MODE, user $A12Z_USER"

# --- 1. files from the device snapshot ---------------------------------------
inst() { install -D -m "$1" "$O/$2" "/$2"; }
inst 644 etc/systemd/system/a12z-globe-fkeys.service
inst 644 etc/systemd/system/a12z-gpu-thermal.service
inst 644 etc/systemd/system/a12z-input-boost.service
inst 644 etc/systemd/system/a12z-powerkey.service
inst 644 etc/systemd/system/a12z-tabletmode.service
inst 644 etc/systemd/system.conf.d/10-a12z-stop-timeout.conf
inst 644 etc/systemd/system/a12z-udc-guard.service
inst 644 etc/systemd/system/j417-rotate.service
inst 644 etc/systemd/system/user@.service.d/10-audio-rt.conf
inst 644 etc/systemd/logind.conf.d/a12z.conf
inst 644 etc/modules-load.d/a12z-uinput.conf
inst 644 etc/udev/rules.d/61-a12z-accel.rules
inst 644 etc/udev/rules.d/62-a12z-als.rules
inst 644 etc/udev/rules.d/63-a12z-boost.rules
inst 644 etc/pipewire/pipewire.conf.d/60-j417-speakers.conf
inst 644 etc/pipewire/pipewire.conf.d/61-j417-mic.conf
inst 644 etc/wireplumber/wireplumber.conf.d/51-j417.conf
inst 644 etc/wireplumber/wireplumber.conf.d/52-j417-speakers-volume.conf
inst 644 usr/local/share/wireplumber/scripts/j417-speakers-volume.lua
inst 644 etc/systemd/user/j417-speakers-prime.service
inst 755 usr/local/bin/j417-speakers-prime
inst 644 etc/environment.d/50-a12z-va.conf
inst 644 etc/firefox-esr/a12z-hwdec.js
inst 644 usr/share/alsa/ucm2/Apple/dispext/dispext.conf
inst 644 usr/share/alsa/ucm2/Apple/dispext/HiFi.conf
inst 755 usr/lib/systemd/system-sleep/a12z
inst 755 usr/local/bin/a12z-globe-fkeys.py
inst 755 usr/local/bin/a12z-gpu-thermal.py
inst 755 usr/local/bin/a12z-input-boost.py
inst 755 usr/local/bin/a12z-powerkey.py
inst 755 usr/local/bin/a12z-tabletmode.py
inst 755 usr/local/sbin/a12z-boot-lba
inst 755 usr/local/sbin/a12z-boot-map
inst 755 usr/local/sbin/a12z-boot-setup
inst 755 usr/local/sbin/a12z-kernel-install
inst 755 usr/local/sbin/a12z-udc-guard
inst 755 usr/local/sbin/a12z-boost
inst 755 usr/local/sbin/a12z-usb-role
inst 755 usr/local/sbin/j417-rotate.py

# the author also appended this to /etc/environment
grep -qx 'LIBVA_DRIVER_NAME=asahi' /etc/environment 2>/dev/null ||
	echo 'LIBVA_DRIVER_NAME=asahi' >> /etc/environment

# HDMI/DP audio: UCM finds the dispext card through this link
mkdir -p /usr/share/alsa/ucm2/conf.d/apple-dispext
ln -sf ../../Apple/dispext/dispext.conf /usr/share/alsa/ucm2/conf.d/apple-dispext/apple-dispext.conf

# --- 2. speaker protection plugin used by 60-j417-speakers.conf --------------
log "building j417_protect.so"
B=$(mktemp -d)
gcc -O2 -fPIC -shared -Wall -o "$B/j417_protect.so" "$HERE/src/j417_protect.c" -lm
install -D -m 644 "$B/j417_protect.so" /usr/lib/ladspa/j417_protect.so
rm -rf "$B"

# --- 3. realtime audio: rtkit is in packages.txt; group as the author did ----
if getent group pipewire >/dev/null; then usermod -aG pipewire "$A12Z_USER"; fi

# --- 4. swap: 2 GiB /swapfile (priority 10) plus swapspace ------------------
SWAPLINE='/swapfile none swap sw,pri=10 0 0'
if [ "$A12Z_MODE" = device ]; then
	# exactly the author's commands
	if ! grep -q /swapfile /etc/fstab; then
		fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap -q /swapfile &&
			echo "$SWAPLINE" >> /etc/fstab
	fi
	swapon -a
else
	# Not in the image: 2 GiB would not fit the shrunk image. A one-shot unit
	# (an addition of this repository) does the author's commands after the
	# file system has been grown on the first boot.
	cat > /etc/systemd/system/a12z-swapfile.service <<EOF
[Unit]
Description=Create /swapfile once, after the root has been grown (A12Z)
ConditionPathExists=!/swapfile
After=a12z-growfs.service
Wants=a12z-growfs.service
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap -q /swapfile && (grep -q /swapfile /etc/fstab || echo "$SWAPLINE" >> /etc/fstab) && swapon -a'
[Install]
WantedBy=multi-user.target
EOF
	systemctl enable a12z-swapfile.service
fi

# --- 5. services ---------------------------------------------------------------
systemctl enable a12z-globe-fkeys.service a12z-gpu-thermal.service a12z-input-boost.service a12z-powerkey.service \
	a12z-tabletmode.service a12z-udc-guard.service j417-rotate.service swapspace.service
# speaker volume kept across restarts (session unit, for every user)
systemctl --global enable j417-speakers-prime.service
# masked in RUN493, unmasked again in RUN534; a no-op on a fresh system
systemctl unmask sleep.target suspend.target >/dev/null 2>&1 || true

# --- 6. hardware video decoding: asahi-va-driver ------------------------------
log "building asahi-va-driver $VA_COMMIT"
B=$(mktemp -d)
curl -fsSL -o "$B/va.tar.gz" "$VA_URL"
tar -C "$B" -xzf "$B/va.tar.gz"
( cd "$B/asahi-va-driver-$VA_COMMIT" && meson setup build && meson install -C build )
rm -rf "$B"
[ -e /usr/lib/aarch64-linux-gnu/dri/asahi_drv_video.so ] ||
	warn "asahi_drv_video.so not where the author has it (/usr/lib/aarch64-linux-gnu/dri/)"

# --- 7. Mesa with the A12Z (G11G) patches ---------------------------------------
if [ -f "$A12Z_INPUTS/mesa-g11.tar.gz" ]; then
	log "installing Mesa to /opt/mesa-g11"
	tar -C / --unlink-first -xzf "$A12Z_INPUTS/mesa-g11.tar.gz"
	[ -d /opt/mesa-g11/lib ] || die "mesa-g11.tar.gz does not contain opt/mesa-g11/lib"
	inst 644 etc/ld.so.conf.d/00-mesa-g11.conf
	mkdir -p /etc/vulkan/icd.d
	if [ -f /opt/mesa-g11/share/vulkan/icd.d/asahi_icd.aarch64.json ]; then
		# what the author did; the file carries the build's API version
		cp /opt/mesa-g11/share/vulkan/icd.d/asahi_icd.aarch64.json /etc/vulkan/icd.d/
	else
		inst 644 etc/vulkan/icd.d/asahi_icd.aarch64.json
	fi
	ldconfig
else
	warn "no $A12Z_INPUTS/mesa-g11.tar.gz: GNOME will run on Debian's Mesa (software rendering)"
fi

# --- 8. firmware from your own device ----------------------------------------
if [ -f "$A12Z_INPUTS/j417-mtfw.bin" ]; then
	# also needed in the root, not only in the initramfs: touch after resume
	install -D -m 644 "$A12Z_INPUTS/j417-mtfw.bin" /lib/firmware/apple/j417-mtfw.bin
else
	warn "no j417-mtfw.bin: touch will not work after resume from sleep"
fi
if [ -d "$A12Z_INPUTS/iosfw" ]; then
	# the renaming of the author's /root/fwinst.sh
	S=$A12Z_INPUTS/iosfw; D=/lib/firmware/brcm; mkdir -p $D
	# module name from the ADT (/arm-io/wlan module-instance): mulana on iPad8,9, mulanb on iPad8,10
	L=${A12Z_WLAN_MODULE:-mulana}; C=M${L#m}; C=${C%?}$(printf %s "${L#mulan}" | tr ab AB)
	W=$S/wifi-4378b1; P=brcmfmac4378b1-pcie.apple,$L
	cp "$W/$L.trx"  "$D/$P.bin"
	cp "$W/$L.clmb" "$D/$P.clm_blob"
	cp "$W/$L.txcb" "$D/$P.txcap_blob"
	for f in "$W"/P-"$L"_M-*_V-?__m-*.txt; do
		b=$(basename "$f" .txt); m=${b#*_M-}; m=${m%%_*}; v=${b#*_V-}; v=${v%%_*}; ver=${b##*__m-}
		cp "$f" "$D/$P-$m-$v-$ver.txt"
	done
	for x in ${C}_OS_MUR:m ${C}_OS_USI:u; do
		k=${x%:*}; l=${x#*:}
		cp "$S"/bt/BCM4378B1_*_PCIE_"${k}"_*.bin "$D/brcmbt4378b1-apple,$L-$l.bin"
		cp "$S"/bt/BCM4378B1_Finalv1_"${k}"_*.ptb "$D/brcmbt4378b1-apple,$L-$l.ptb"
	done
	ls -la $D
else
	warn "no iosfw/: no Wi-Fi/Bluetooth firmware in the root"
fi

# --- 9. GNOME: extension and hardware-related settings -----------------------
EXT_DIR=$HOME_DIR/.local/share/gnome-shell/extensions/$EXT_UUID
B=$(mktemp -d)
if [ -f "$A12Z_INPUTS/$EXT_ZIP_NAME" ]; then
	cp "$A12Z_INPUTS/$EXT_ZIP_NAME" "$B/ext.zip"
else
	curl -fsSL -o "$B/ext.zip" "$EXT_URL"
fi
rm -rf "$EXT_DIR" && mkdir -p "$EXT_DIR"
python3 -m zipfile -e "$B/ext.zip" "$EXT_DIR"
if [ -d "$EXT_DIR/schemas" ] && [ ! -f "$EXT_DIR/schemas/gschemas.compiled" ]; then
	glib-compile-schemas "$EXT_DIR/schemas"
fi
chown -R "$A12Z_USER:" "$HOME_DIR/.local"
rm -rf "$B"

# The author set these per user with gsettings. Here they are system-wide
# defaults (dconf "local" database); a user can still change them.
mkdir -p /etc/dconf/profile /etc/dconf/db/local.d
if [ ! -f /etc/dconf/profile/user ]; then
	printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
elif ! grep -qx 'system-db:local' /etc/dconf/profile/user; then
	echo 'system-db:local' >> /etc/dconf/profile/user
fi
cat > /etc/dconf/db/local.d/00-a12z <<'EOF'
# A12Z iPad: hardware-related GNOME settings, values from the author's dconf dump.
# Side button: a12z-powerkey.service handles it, GNOME must do nothing.
# Idle: no automatic dimming/blanking/suspend; ambient brightness by the extension.
[org/gnome/settings-daemon/plugins/power]
power-button-action='nothing'
idle-dim=false
ambient-enabled=false
sleep-inactive-ac-type='nothing'
sleep-inactive-battery-type='nothing'

[org/gnome/desktop/session]
idle-delay=uint32 0

# The user has no password: a lock screen could not be unlocked.
[org/gnome/desktop/screensaver]
lock-enabled=false

# Minimise/maximise buttons, easier to hit with a finger.
[org/gnome/desktop/wm/preferences]
button-layout='appmenu:minimize,maximize,close'

[org/gnome/shell]
enabled-extensions=['adaptive-brightness@dmy3k.github.io']

# Lux to backlight curve for the ct720 light sensor (lux scale 0.5, 62-a12z-als.rules).
[org/gnome/shell/extensions/adaptive-brightness]
brightness-buckets=[(uint32 0, uint32 20, 0.5), (5, 200, 0.69999999999999996), (50, 650, 0.84999999999999998), (350, 2000, 1.0), (1000, 10000, 1.0)]
# Keyboard backlight of a Smart Connector keyboard, one level per bucket.
# GNOME offers the 0..100 LED in 21 steps and the extension counts in those
# (its default 2/1/0/0/0 is 10 % and 5 %); off after 30 s without input.
keyboard-backlight-levels=[uint32 20, 14, 8, 4, 0]
keyboard-idle-timeout=uint32 30
EOF
dconf update

# --- 10. KDE Plasma (A12Z_DESKTOP=kde) ------------------------------------------
# What the author did on the device on 2026-12-16, with GNOME already
# installed: Plasma 6.3 from Debian, sddm with automatic login into the
# Wayland session, and the pieces Plasma lacks on this machine.
if [ "$A12Z_DESKTOP" = kde ]; then
	log "installing KDE Plasma"
	KPKGS=$(grep -v '^[[:space:]]*#' "$HERE/packages-kde.txt" | awk 'NF { print $1 }')
	DEBIAN_FRONTEND=noninteractive apt-get update -q
	# shellcheck disable=SC2086
	DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends $KPKGS
	for f in kwinrc kscreenlockerrc kwalletrc powerdevilrc; do
		install -D -m 644 "$O/kde/etc/xdg/$f" "/etc/xdg/$f"
	done
	install -D -m 644 "$O/kde/etc/sddm.conf.d/10-a12z.conf" /etc/sddm.conf.d/10-a12z.conf
	sed -i "s/@USER@/$A12Z_USER/" /etc/sddm.conf.d/10-a12z.conf
	# brightness of screen and keyboard from the light sensor: Plasma has none.
	# A session unit bound to plasma-workspace.target, so GNOME never starts it.
	inst 755 usr/local/bin/a12z-autobrightness.py
	inst 644 etc/systemd/user/a12z-autobrightness.service
	systemctl --global enable a12z-autobrightness.service
	# KWin would start at scale 1 on the 264 dpi panel: set 1.75 at the first login
	KCFG=$HOME_DIR/.config
	if [ ! -f "$KCFG/kwinoutputconfig.json" ]; then
		mkdir -p "$KCFG/autostart"
		cat > "$KCFG/autostart/a12z-scale.desktop" <<'KSCALE'
[Desktop Entry]
Type=Application
Name=A12Z display scale (first login)
Exec=sh -c 'kscreen-doctor output.eDP-1.scale.1.75; rm -f "$HOME/.config/autostart/a12z-scale.desktop"'
OnlyShowIn=KDE;
KSCALE
		chown -R "$A12Z_USER:" "$KCFG"
	fi
	# sddm instead of gdm3 (gdm3 stays installed)
	echo /usr/bin/sddm > /etc/X11/default-display-manager
	systemctl disable gdm3.service >/dev/null 2>&1 || true
	ln -sf /usr/lib/systemd/system/sddm.service /etc/systemd/system/display-manager.service
fi

if [ "$A12Z_MODE" = device ]; then
	systemctl daemon-reload
	udevadm control --reload
	log "done; reboot to apply everything"
else
	log "done"
fi
