# Copyright 2012 The ChromiumOS Authors
# Distributed under the terms of the GNU General Public License v2
#
# Board fork of chromeos-login-0.0.2-r6183 that applies
# patches/login_manager/nvidia-generic-local-accounts.patch.
# A non-cros_workon emerge builds CROS_WORKON_TREE and ignores a dirty
# src/platform2, which is how stock session_manager reached the installed disk.

EAPI=7

CROS_WORKON_COMMIT="b76bfbcbfe67d9180873922c0a461e905ddc6e0e"
CROS_WORKON_TREE=("f4339ee193758f80b4929a2b744f2265610f17c1" "39704e809f53394d1ac559da4eba8c75ca62270d" "137590c8555b317a4697f32b1d764542e7cb5501" "8f43dfd7edbac2a1aa65be54dfb9e8a923f456dd" "55903d6d672e8bdad40486765d522b08aa485668" "031d07cf0a57602150de470533cda1d36b865142" "c1d16bb890545c9052cc58e18508b05fc31b0b1d" "1af309946199432d1807ca5888524842bb7430d3" "f3518f15223e8f89e2057bb3cc2c829d57927edf" "f91b6afd5f2ae04ee9a2c19109a3a4a36f7659e6")
CROS_WORKON_INCREMENTAL_BUILD=1
CROS_WORKON_LOCALNAME="platform2"
CROS_WORKON_PROJECT="chromiumos/platform2"
CROS_WORKON_OUTOFTREE_BUILD=1
# TODO(b/187784160): Avoid directly including headers from other packages.
CROS_WORKON_SUBTREE="common-mk chromeos-config libcontainer libcrossystem libpasswordprovider login_manager libsegmentation libstorage metrics .gn"

PLATFORM_SUBDIR="login_manager"

# Do not run test parallelly until unit tests are fixed.
# shellcheck disable=SC2034
PLATFORM_PARALLEL_GTEST_TEST="no"

inherit tmpfiles cros-workon cros-unibuild platform cros-protobuf systemd user

DESCRIPTION="Login manager for Chromium OS."
HOMEPAGE="https://chromium.googlesource.com/chromiumos/platform2/+/HEAD/login_manager/"
SRC_URI=""

LICENSE="BSD-Google"
KEYWORDS="*"
IUSE="apply_landlock_policy arc_adb_sideloading cheets flex_id fuzzer
	+apply_landlock_policy +login_apply_no_new_privs +login_enable_crosh_sudo systemd test
	user_session_isolation"

COMMON_DEPEND="chromeos-base/bootstat:=
	chromeos-base/chromeos-config-tools:=
	chromeos-base/minijail:=
	chromeos-base/cryptohome:=
	chromeos-base/libcontainer:=
	chromeos-base/libcrossystem:=
	chromeos-base/libpasswordprovider:=
	chromeos-base/libsegmentation:=
	chromeos-base/libstorage:=
	>=chromeos-base/metrics-0.0.1-r3152:=
	chromeos-base/vpd:=
	dev-libs/nspr:=
	dev-libs/nss:=
	fuzzer? ( dev-libs/libprotobuf-mutator:= )
	sys-apps/dbus:=
	sys-apps/util-linux:=
"

RDEPEND="${COMMON_DEPEND}
	acct-group/session_manager
	acct-user/session_manager
	flex_id? ( chromeos-base/flex_id:= )
"

DEPEND="${COMMON_DEPEND}
	>=chromeos-base/protofiles-0.0.43:=
	chromeos-base/system_api:=[fuzzer?]
	chromeos-base/vboot_reference:=
	test? (
		dev-util/shunit2
		sys-process/procps
		sys-process/lsof
	)
	sys-apps/rootdev
"

BDEPEND="
	app-crypt/nss
	chromeos-base/chromeos-dbus-bindings
"

src_prepare() {
	# PLATFORM_SUBDIR makes ${S} the login_manager directory. The patch paths
	# are relative to the platform2 work root.
	local setup_cc="${S}/chrome_setup.cc"
	local platform2_root="${S}/.."
	[[ -f "${setup_cc}" ]] || die "chrome_setup.cc missing under ${S}"

	if grep -q 'nvidia-generic: skip Gaia OOBE' "${setup_cc}"; then
		einfo "login_manager local-account patch already present"
	else
		eapply -p1 --directory="${platform2_root}" \
			"${FILESDIR}/nvidia-generic-local-accounts.patch"
	fi
	grep -q 'nvidia-generic: skip Gaia OOBE' "${setup_cc}" \
		|| die "login_manager local-account patch missing after src_prepare"

	local subprocess_cc="${S}/subprocess.cc"
	if grep -q 'nvidia-generic: GRUB ChromiumOS can report cros_debug' "${subprocess_cc}"; then
		einfo "login_manager crosh-sudo patch already present"
	else
		eapply -p1 --directory="${platform2_root}" \
			"${FILESDIR}/nvidia-generic-crosh-sudo.patch"
	fi
	grep -q 'nvidia-generic: GRUB ChromiumOS can report cros_debug' "${subprocess_cc}" \
		|| die "login_manager crosh-sudo patch missing after src_prepare"
	grep -q -- '--system-developer-mode' "${setup_cc}" \
		|| die "login_manager --system-developer-mode missing after src_prepare"

	default
}

pkg_preinst() {
	enewgroup policy-readers
}

platform_pkg_test() {
	local tests=( session_manager_test )

	# Qemu doesn't support signalfd currently, and it's not clear how
	# feasible it is to implement :(.
	# So, filter out the tests that rely on signalfd().
	local gtest_qemu_filter=""
	if ! use x86 && ! use amd64; then
		gtest_qemu_filter+="-ChildExitHandlerTest.*"
		gtest_qemu_filter+=":SessionManagerProcessTest.*"
	fi

	local test_bin
	for test_bin in "${tests[@]}"; do
		platform_test "run" "${OUT}/${test_bin}" "0" "" "${gtest_qemu_filter}"
	done

	if use x86 || use amd64; then
		platform_test "run" "./init/scripts/ui-killers-helper_unittest"
	fi
}

src_install() {
	platform_src_install

	# Adding init scripts.
	if use systemd; then
		systemd_dounit init/systemd/*
		systemd_enable_service x-started.target
		systemd_enable_service multi-user.target ui.target
		systemd_enable_service ui.target ui.service
		systemd_enable_service ui.service machine-info.service
		systemd_enable_service login-prompt-visible.target send-uptime-metrics.service
		systemd_enable_service login-prompt-visible.target ui-init-late.service
		systemd_enable_service start-user-session.target login.service
		systemd_enable_service system-services.target ui-collect-machine-info.service
	fi

	dotmpfiles tmpfiles.d/chromeos-login.conf

	# For user session processes.
	dodir /etc/skel/log

	# For user NSS database
	diropts -m0700
	# Need to dodir each directory in order to get the opts right.
	dodir /etc/skel/.pki
	dodir /etc/skel/.pki/nssdb
	# Yes, the created (empty) DB does work on ARM, x86 and x86_64.
	certutil -N -d "sql:${D}/etc/skel/.pki/nssdb" -f <(echo '') || die

	# Create daemon store directories.
	local daemon_store="/etc/daemon-store/session_manager"
	dodir "${daemon_store}"
	fperms 0700 "${daemon_store}"
	fowners root:root "${daemon_store}"

	local fuzzers=(
		login_manager_validator_utils_fuzzer
		login_manager_validator_utils_policy_desc_fuzzer
	)

	local fuzzer
	for fuzzer in "${fuzzers[@]}"; do
		# fuzzer_component_id is unknown/unlisted
		platform_fuzzer_install "${S}"/OWNERS "${OUT}/${fuzzer}"
	done
}
