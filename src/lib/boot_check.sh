#!/bin/bash

# boot_check.sh: Check boot deployment before recommending a reboot
# https://github.com/CachyOS/cachy-update
# SPDX-License-Identifier: GPL-3.0-or-later

boot_verification_enabled() {
	[ -z "${boot_check_container}" ] && {
		[ -n "${boot_check_active}" ] ||
			[ -f /etc/pacman.d/hooks/05-cachyos-boot-deployment-pending.hook ]
	}
}

check_boot_deployment() {
	local response status=0 noninteractive="-n"

	boot_verification_enabled || return 0
	boot_check_active="true"
	boot_deployment_verified=""
	# shellcheck disable=SC2154
	if [ "${su_cmd}" == "run0" ]; then
		noninteractive="--no-ask-password"
	fi

	# Encoding preserves every byte, including the final newline, in Bash.
	response=$(
		set -o pipefail
		"${su_cmd}" "${noninteractive}" /usr/bin/cachyos-boot-check --protocol=1 | base64 --wrap=0
	) || status=$?

	case "${status}:${response}" in
		"0:$(printf '%s\n' 'cachyos-boot-check-v1:valid' | base64 --wrap=0)")
			# shellcheck disable=SC2034
			boot_deployment_verified="true"
			return 0
		;;
		"1:$(printf '%s\n' 'cachyos-boot-check-v1:invalid' | base64 --wrap=0)")
			warning_msg "$(eval_gettext "Boot deployment checks failed. Repair and verify the boot configuration before rebooting.\n")" >&2
		;;
		*)
			warning_msg "$(eval_gettext "Boot deployment could not be verified. Check the boot configuration before rebooting.\n")" >&2
		;;
	esac
	return 1
}

check_boot_after_package_operation() {
	# shellcheck disable=SC2154
	if [ -n "${boot_update_attempted}" ]; then
		check_boot_deployment
	fi
}
