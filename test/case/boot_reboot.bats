setup() {
	libdir="${BATS_TEST_TMPDIR}/lib"
	statedir="${BATS_TEST_TMPDIR}/state"
	name="arch-update-${BATS_TEST_TMPDIR//\//-}"
	calls="${BATS_TEST_TMPDIR}/calls"
	pending_hook="${BATS_TEST_TMPDIR}/pending.hook"
	mkdir -p "${libdir}" "${statedir}"
	touch "${calls}" "${pending_hook}"
	for lib in full_upgrade kernel_reboot list_packages orphan_packages update; do
		ln -s "${BATS_TEST_DIRNAME}/../../src/lib/${lib}.sh" "${libdir}/"
	done
	sed 's|/etc/pacman.d/hooks/05-cachyos-boot-deployment-pending.hook|"${pending_hook}"|g' \
		"${BATS_TEST_DIRNAME}/../../src/lib/boot_check.sh" > "${libdir}/boot_check.sh"
	touch "${libdir}"/{check_updates,list_news,packages_cache,restart_services}.sh
	su_cmd="sudo"
	aur_helper="aur"
	pacman_color_opt="never"
	no_color="true"
	packages="linux-cachyos old -> new"
	boot_reply='cachyos-boot-check-v1:valid\n'
	boot_status=0
	update_answer="y"
	reboot_answer="y"
}

teardown() {
	rm -f -- "/tmp/${name}.lock"
}

eval_gettext() { printf '%b' "${1}"; }
main_msg() { printf '%s\n' "${1}"; }
info_msg() { main_msg "${1}"; }
error_msg() { main_msg "${1}"; }
warning_msg() { main_msg "${1}"; }
icon_updates-available() { :; }
icon_up-to-date() { :; }
quit_msg() { :; }
tput() { :; }
sleep() { :; }
uname() { printf '%s\n' "${name}-test-release"; }
systemd-detect-virt() { [ -n "${container}" ]; }
systemctl() { printf '%s\n' "systemctl ${*}" >> "${calls}"; }
aur() { printf '%s\n' "aur ${*}" >> "${calls}"; }

ask_msg() {
	main_msg "${1}"
	case "${1}" in
		'Proceed with update? [Y/n]') answer="${update_answer}";;
		'Would you like to reboot now? [y/N]')
			if [ -n "${disable_after_prompt}" ]; then rm -- "${pending_hook}"; fi
			answer="${reboot_answer}"
			;;
		'Would you like to remove this orphan package'*) answer="y";;
		*) return 1;;
	esac
}

pacman() {
	case "${*}" in
		'-Q kernel-modules-hook') [ "${preservation}" == "kernel-modules-hook" ];;
		'-Q mkmm') [ "${preservation}" == "mkmm" ];;
		'-Qtdq') [ -z "${orphan}" ] || printf '%s\n' "${orphan}";;
		*) return 1;;
	esac
}

sudo() {
	printf '%s\n' "${*}" >> "${calls}"
	case "${*}" in
		'pacman --color never -Syu')
			if [ -n "${enable_during_update}" ]; then touch "${pending_hook}"; fi
			if [ -n "${disable_during_update}" ]; then rm -- "${pending_hook}"; fi
			if [ -n "${replace_reboot_library}" ]; then
				rm -- "${libdir}/kernel_reboot.sh"
				printf '%s\n' 'main_msg "Replacement reboot handler ran"' > "${libdir}/kernel_reboot.sh"
			fi
			return "${pacman_status:-0}"
			;;
		'pacman --color never -Rns '*) return 0;;
		'-n /usr/bin/cachyos-boot-check --protocol=1')
			# Make an interrupted deployment visible during the confirmation delay.
			if [ -n "${invalidate_before_reboot}" ] &&
				[ "$(grep -cF -- '-n /usr/bin/cachyos-boot-check --protocol=1' "${calls}")" -gt 1 ]; then
				printf '%s\n' 'cachyos-boot-check-v1:invalid'
				return 1
			fi
			printf '%b' "${boot_reply}"
			return "${boot_status}"
		;;
		*) return 99;;
	esac
}

run0() {
	if [ "${1}" == "--no-ask-password" ]; then
		sudo -n "${@:2}"
	else
		sudo "${@}"
	fi
}

run_upgrade() {
	printf '%s' "${packages}" > "${statedir}/last_updates_check_packages"
	printf '%s' "${aur_packages}" > "${statedir}/last_updates_check_aur"
	touch "${statedir}/last_updates_check_flatpak"
	run source "${libdir}/full_upgrade.sh"
}

assert_no_reboot() {
	[[ "${output}" != *"Would you like to reboot now?"* ]]
	! grep -Fq 'systemctl reboot' "${calls}"
}

@test "verified upgrade keeps the prompt and rechecks immediately before reboot" {
	run_upgrade
	[ "${status}" -eq 0 ]
	[[ "${output}" == *"Would you like to reboot now?"* ]]
	[[ "${output}" == *"The update has been applied"* ]]
	[ "$(tail -n 2 "${calls}")" = $'-n /usr/bin/cachyos-boot-check --protocol=1\nsystemctl reboot' ]
	[ "$(grep -cF -- '-n /usr/bin/cachyos-boot-check --protocol=1' "${calls}")" -eq 2 ]
}

@test "stale deployment blocks advice even when old modules are preserved" {
	boot_reply='cachyos-boot-check-v1:invalid\n'
	boot_status=1
	for preservation in kernel-modules-hook mkmm; do
		run_upgrade
		[[ "${output}" == *"Boot deployment checks failed"* ]]
		[[ "${output}" != *"The update has been applied"* ]]
		assert_no_reboot
	done
}

@test "incompatible, malformed or unavailable validator cannot authorize a pending reboot" {
	packages=""
	for boot_reply in '' 'cachyos-boot-check-v2:valid\n' 'cachyos-boot-check-v1:valid' \
		'cachyos-boot-check-v1:valid\n\n' 'cachyos-boot-check-v1:va\0000lid\n'; do
		run_upgrade
		[[ "${output}" == *"Boot deployment could not be verified"* ]]
		assert_no_reboot
	done
	boot_reply='cachyos-boot-check-v1:valid\n'
	boot_status=127
	run_upgrade
	[[ "${output}" == *"Boot deployment could not be verified"* ]]
	assert_no_reboot
}

@test "an invalid result after a valid prompt prevents reboot and decline advice" {
	invalidate_before_reboot="true"
	for reboot_answer in y n; do
		: > "${calls}"
		run_upgrade
		[[ "${output}" == *"Would you like to reboot now?"* ]]
		[[ "${output}" == *"Boot deployment checks failed"* ]]
		[[ "${output}" != *"Please, consider rebooting"* ]]
		! grep -Fq 'systemctl reboot' "${calls}"
	done
}

@test "nonzero pacman status still checks and warns about invalid deployment" {
	pacman_status=1
	boot_reply='cachyos-boot-check-v1:invalid\n'
	boot_status=1
	run_upgrade
	[ "${status}" -eq 5 ]
	[[ "${output}" == *"Boot deployment checks failed"* ]]
	assert_no_reboot
}

@test "AUR and orphan operations check opted-in boot state with preserved modules" {
	packages=""
	preservation="kernel-modules-hook"
	boot_reply='cachyos-boot-check-v1:unknown\n'
	boot_status=2
	aur_packages="linux-custom old -> new"
	run_upgrade
	[[ "${output}" == *"Boot deployment could not be verified"* ]]
	assert_no_reboot
	aur_packages=""
	orphan="linux-unused"
	run_upgrade
	[[ "${output}" == *"Boot deployment could not be verified"* ]]
	assert_no_reboot
}

@test "initial cancellation and container updates do not run boot validation" {
	update_answer="n"
	run_upgrade
	[ "${status}" -eq 4 ]
	[ ! -s "${calls}" ]
	update_answer="y"
	container="true"
	run_upgrade
	[[ "${output}" == *"The update has been applied"* ]]
	[ "$(cat "${calls}")" = 'pacman --color never -Syu' ]
	assert_no_reboot
}

@test "no-op run retains decline advice only after noninteractive run0 verification" {
	su_cmd="run0"
	packages=""
	reboot_answer="n"
	run_upgrade
	[[ "${output}" == *"Please, consider rebooting"* ]]
	[ "$(grep -cF -- '-n /usr/bin/cachyos-boot-check --protocol=1' "${calls}")" -eq 2 ]
	! grep -Fq 'systemctl reboot' "${calls}"
}

@test "absent and masked opt-ins keep legacy reboot advice without a checker" {
	rm -- "${pending_hook}"
	boot_status=127
	for marker in absent masked; do
		if [ "${marker}" == masked ]; then ln -s /dev/null "${pending_hook}"; fi
		: > "${calls}"
		run_upgrade
		[[ "${output}" == *"Would you like to reboot now?"* ]]
		[ "$(cat "${calls}")" = $'pacman --color never -Syu\nsystemctl reboot' ]
	done
}

@test "opting in during an update requires verification even with preserved modules" {
	rm -- "${pending_hook}"
	enable_during_update="true"
	preservation="mkmm"
	boot_status=127
	run_upgrade
	[[ "${output}" == *"Boot deployment could not be verified"* ]]
	assert_no_reboot
}

@test "a run that starts opted in still verifies if the marker is removed" {
	disable_during_update="true"
	boot_status=127
	run_upgrade
	[[ "${output}" == *"Boot deployment could not be verified"* ]]
	assert_no_reboot
}

@test "late activation stays in effect through confirmation and a library replacement" {
	rm -- "${pending_hook}"
	enable_during_update="true"
	disable_after_prompt="true"
	replace_reboot_library="true"
	invalidate_before_reboot="true"
	run_upgrade
	[[ "${output}" == *"Would you like to reboot now?"* ]]
	[[ "${output}" == *"Boot deployment checks failed"* ]]
	[[ "${output}" != *"Replacement reboot handler ran"* ]]
	[ "$(grep -cF -- '-n /usr/bin/cachyos-boot-check --protocol=1' "${calls}")" -eq 2 ]
	! grep -Fq 'systemctl reboot' "${calls}"
}
