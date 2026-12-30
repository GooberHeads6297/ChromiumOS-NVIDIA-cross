# Copyright 2026 The ChromiumOS-NVIDIA-cross Authors
# Distributed under the terms of a BSD-style licence.

EAPI=7

DESCRIPTION="TPM/cryptohome resilience helpers and local-account bring-up for nvidia-generic"
HOMEPAGE=""

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="-* amd64"
IUSE=""

RDEPEND="
	chromeos-base/cryptohome
	dev-lang/python
"
DEPEND=""

S="${WORKDIR}"

src_install() {
	dosbin "${FILESDIR}/create-local-account.sh"
	dosbin "${FILESDIR}/register-local-login.sh"
	newsbin "${FILESDIR}/chrome-nvidia-egl" chrome-nvidia-egl
	# CrOS QA forbids subdirs under /usr/sbin. Keep flat sbin names + a copy
	# under share (copy-sbin-scripts-to-disk.sh still uses /usr/sbin/scripts/).
	newsbin "${FILESDIR}/scripts/debug.sh" nvidia-generic-debug
	newsbin "${FILESDIR}/scripts/enable-nvidia-egl.sh" enable-nvidia-egl
	newsbin "${FILESDIR}/scripts/create-nvidia-nodes.sh" create-nvidia-nodes
	newsbin "${FILESDIR}/scripts/nvidia-gui-bringup.sh" nvidia-gui-bringup
	newsbin "${FILESDIR}/nvidia-generic-clear-flag.sh" nvidia-generic-clear-flag
	newsbin "${FILESDIR}/nvidia-generic-bootlog.sh" nvidia-generic-bootlog
	newsbin "${FILESDIR}/scripts/disable-gaia-after-local-account.sh" \
		disable-gaia-after-local-account
	newsbin "${FILESDIR}/scripts/capture-chrome-logs.sh" capture-chrome-logs
	exeinto /usr/share/chromiumos-nvidia-cross/scripts
	doexe "${FILESDIR}/scripts/debug.sh"
	doexe "${FILESDIR}/scripts/enable-nvidia-egl.sh"
	doexe "${FILESDIR}/scripts/create-nvidia-nodes.sh"
	doexe "${FILESDIR}/scripts/nvidia-gui-bringup.sh"
	doexe "${FILESDIR}/scripts/disable-gaia-after-local-account.sh"
	doexe "${FILESDIR}/scripts/capture-chrome-logs.sh"

	dosbin "${FILESDIR}/ensure-software-tpm.sh"
	dosbin "${FILESDIR}/collect-auth-debug.sh"
	dosbin "${FILESDIR}/verify-local-account.sh"
	dosbin "${FILESDIR}/verify-auth-bringup.sh"
	dosbin "${FILESDIR}/verify-crostini-host.sh"
	newsbin "${FILESDIR}/enable-crosh-sudo.sh" enable-crosh-sudo
	newsbin "${FILESDIR}/nvidia-rw-rootfs.sh" nvidia-rw-rootfs
	newsbin "${FILESDIR}/nvidia-install.sh" nvidia-install
	newsbin "${FILESDIR}/setup-steam-container-host.sh" setup-steam-container
	newsbin "${FILESDIR}/nvidia-steam-mount.sh" nvidia-steam-mount
	newsbin "${FILESDIR}/nvidia-steam-prepare.sh" nvidia-steam-prepare
	newsbin "${FILESDIR}/nvidia-steam-setup.sh" nvidia-steam-setup
	newsbin "${FILESDIR}/nvidia-steam-launch-watch.sh" nvidia-steam-launch-watch
	newsbin "${FILESDIR}/set-display-name.sh" set-display-name

	insinto /usr/share/chromiumos-nvidia-cross
	doins "${FILESDIR}/chrome_dev.conf.auth"
	doins "${FILESDIR}/chrome_dev.conf.display"
	doins "${FILESDIR}/local-account-setup.py"
	doins "${FILESDIR}/crosh-wrapper.sh"
	doins "${FILESDIR}/99-nvidia-crosh-sudo"
	fperms 0755 /usr/share/chromiumos-nvidia-cross/local-account-setup.py
	fperms 0755 /usr/share/chromiumos-nvidia-cross/crosh-wrapper.sh

	insinto /usr/share/chromiumos-nvidia-cross/local-account-ext
	doins "${FILESDIR}/local-account-ext/manifest.json"
	doins "${FILESDIR}/local-account-ext/background.js"
	doins "${FILESDIR}/local-account-ext/popup.html"

	exeinto /usr/share/chromiumos-nvidia-cross
	newexe "${FILESDIR}/collect-auth-debug.sh" collect-auth-debug.sh
	newexe "${FILESDIR}/verify-local-account.sh" verify-local-account.sh
	newexe "${FILESDIR}/verify-auth-bringup.sh" verify-auth-bringup.sh
	newexe "${FILESDIR}/verify-crostini-host.sh" verify-crostini-host.sh
	newexe "${FILESDIR}/setup-steam-container.sh" setup-steam-container.sh
	newexe "${FILESDIR}/steam-launch.sh" steam-launch.sh
	newexe "${FILESDIR}/nvidia-xdg-open.sh" nvidia-xdg-open.sh
	newexe "${FILESDIR}/overlay-app-launch.sh" overlay-app-launch.sh
	newexe "${FILESDIR}/minecraft-launch.sh" minecraft-launch.sh
	insinto /usr/share/chromiumos-nvidia-cross/icons
	doins "${FILESDIR}/icons/minecraft.png"
	insinto /usr/share/chromiumos-nvidia-cross
	doins "${FILESDIR}/rtx-displays.conf"
	doins "${FILESDIR}/nvidia-gl-select.c"
	doins "${FILESDIR}/00_nvidia_select.json"
	doins "${FILESDIR}/libnvidia-gl-select.so"

	insinto /etc/init
	doins "${FILESDIR}/nvidia-generic-auth-chrome.conf"
	doins "${FILESDIR}/local-account-setup.conf"
	newins "${FILESDIR}/ui.override" ui.override
	doins "${FILESDIR}/nvidia-devnodes.conf"
	doins "${FILESDIR}/nvidia-generic-auto-debug.conf"
	doins "${FILESDIR}/nvidia-generic-bootlog.conf"
	doins "${FILESDIR}/nvidia-gui-bringup.conf"
	doins "${FILESDIR}/enable-crosh-sudo.conf"
	doins "${FILESDIR}/nvidia-steam-mount.conf"
	doins "${FILESDIR}/nvidia-steam-prepare.conf"
	doins "${FILESDIR}/nvidia-steam-setup.conf"
	doins "${FILESDIR}/nvidia-steam-launch-watch.conf"

	insinto /etc
	newins "${FILESDIR}/chrome_dev.conf.auth" chrome_dev.conf.nvidia-generic-auth

	insinto /etc/sudoers.d
	newins "${FILESDIR}/99-nvidia-crosh-sudo" 99-nvidia-crosh-sudo
	fperms 0440 /etc/sudoers.d/99-nvidia-crosh-sudo
}

pkg_postinst() {
	elog "nvidia-generic-auth installed. GUI: http://127.0.0.1:17891/"
	elog "Desktop crosh: shell, then sudo. Steam: sudo setup-steam-container steam"
}
