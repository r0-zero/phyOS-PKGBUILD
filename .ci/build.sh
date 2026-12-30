#!/usr/bin/env bash
# Build one package in a clean Arch Linux container, without signing.
# Signing happens later in the publish job, so no key is ever present while
# a source repository's build scripts run.
#
# Usage: build.sh <package dir> <pkgrel> <out dir>
# Runs as root inside an archlinux:base-devel container.
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

dir="$1" rel="$2" out="$3"
mkdir -p "$out"

set_pkgrel "$dir" "$rel"

# phyOS-repo, so PKGBUILDs can depend on other phyOS packages. Trust only the
# keys shipped in phyOS-keyring's trusted list.
pacman-key --init >/dev/null
pacman-key --add "$TOP_DIR/SERV/phyOS-keyring-20240603/phyOS.gpg" >/dev/null
while IFS=: read -r fpr _; do
	[[ -n "$fpr" ]] && pacman-key --lsign-key "$fpr" >/dev/null
done <"$TOP_DIR/SERV/phyOS-keyring-20240603/phyOS-trusted"
if ! grep -q '^\[phyOS-repo\]' /etc/pacman.conf; then
	cat >>/etc/pacman.conf <<'EOF'

[phyOS-repo]
SigLevel = Required DatabaseOptional
Server = https://r0-zero.github.io/$repo/$arch
EOF
fi
pacman -Syu --noconfirm --needed git sudo >/dev/null

id builder >/dev/null 2>&1 || useradd -m builder
echo 'builder ALL=(root) NOPASSWD: /usr/bin/pacman' >/etc/sudoers.d/builder
chown -R builder: "$TOP_DIR/$dir" "$out"

# dunst needs pod2man from core_perl; a non-login shell does not have it.
export PATH="$PATH:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl"

# No -debug packages from CI; a PKGBUILD's own options=(debug) still wins.
install -d -o builder /home/builder/.config/pacman
echo 'OPTIONS+=(!debug)' >/home/builder/.config/pacman/makepkg.conf
chown builder: /home/builder/.config/pacman/makepkg.conf

sudo -u builder --preserve-env=PATH bash -c '
	set -euo pipefail
	cd "$1"
	export PKGDEST="$2" PACKAGER="phyOS CI (GitHub Actions)"
	# -s installs dependencies; check() runs by default, so tests gate the build.
	makepkg -s --noconfirm --cleanbuild --clean
' _ "$TOP_DIR/$dir" "$out"

ls -l "$out"
