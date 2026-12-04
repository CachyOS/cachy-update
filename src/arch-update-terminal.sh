#!/bin/bash

# arch-update-terminal.sh: Launch Arch-Update in the user's preferred terminal emulator
# https://github.com/CachyOS/cachy-update
# SPDX-License-Identifier: GPL-3.0-or-later

# Terminal selection is delegated to platform-neutral mechanisms, in this order:
# 1. TERMINAL (explicit user choice, may include arguments)
# 2. xdg-terminal-exec (freedesktop Default Terminal Execution specification)
# 3. exo-open on XFCE
# 4. x-terminal-emulator on Debian-based distributions
# 5. GLib's known terminal list through a dedicated .desktop file (legacy fallback)

# shellcheck disable=SC2154 # Environment variables provided by the user's session
app="arch-update"

if [ -n "${TERMINAL:-}" ]; then
	read -r -a terminal_command <<< "${TERMINAL}"
	if [ "${#terminal_command[@]}" -gt 0 ] && command -v "${terminal_command[0]}" >/dev/null 2>&1; then
		exec_arg="${TERMINAL_EXEC_ARG:--e}"
		if [ -n "${exec_arg}" ]; then
			exec "${terminal_command[@]}" "${exec_arg}" "${app}" "$@"
		fi
		exec "${terminal_command[@]}" "${app}" "$@"
	fi
fi

if command -v xdg-terminal-exec >/dev/null 2>&1; then
	exec xdg-terminal-exec -- "${app}" "$@"
fi

desktop="${XDG_CURRENT_DESKTOP:-}"
desktop="${desktop,,}"
case "${desktop}" in
	*xfce*)
		if command -v exo-open >/dev/null 2>&1; then
			exec exo-open --launch TerminalEmulator "${app}" "$@"
		fi
		;;
esac

if command -v x-terminal-emulator >/dev/null 2>&1; then
	exec x-terminal-emulator -e "${app}" "$@"
fi

desktop_file=""
for dir in "${XDG_DATA_HOME:-${HOME}/.local/share}/applications" "/usr/local/share/applications" "/usr/share/applications"; do
	if [ -f "${dir}/${app}-gio.desktop" ]; then
		desktop_file="${dir}/${app}-gio.desktop"
		break
	fi
done

if [ -n "${desktop_file}" ] && command -v gio >/dev/null 2>&1; then
	if gio launch "${desktop_file}"; then
		exit 0
	fi
fi

printf >&2 '%s\n' "Cachy-Update: could not launch a terminal emulator. Set TERMINAL or install and configure xdg-terminal-exec."
exit 1
