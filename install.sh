#!/usr/bin/env bash
# Installs or updates the OLED Blackout KWin script, asks which monitor to
# manage, writes the settings and (re)starts the script.
set -euo pipefail

ID="oledblackout"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$HERE/package"
INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/kwin/scripts/$ID"
REFRESH="$INSTALL_DIR/contents/code/refresh-outputs.sh"
SYNC="$INSTALL_DIR/contents/code/sync-away-time.sh"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT="$ID-refresh.service"
IDLE_UNIT="$ID-idle.service"
LIB_DIR="$HOME/.local/lib/$ID"
KWIN_DBUS=(dbus-send --session --type=method_call --dest=org.kde.KWin /KWin org.kde.KWin.reconfigure)

# Reduces every comma-separated entry to its output name. Settings saved from
# the dropdown in System Settings look like
# "DP-1 - Brand Model - 1920x1080 @ 60 Hz".
output_names() {
    printf '%s' "$1" | awk -F, '{
        out = ""
        for (i = 1; i <= NF; i++) {
            split($i, w, " ")
            if (w[1] != "")
                out = out (out == "" ? "" : ", ") w[1]
        }
        print out
    }'
}

# Compiles the small helper that reports "no input for N minutes" (source in
# helper/). Returns non-zero if the build tools are missing.
build_helper() {
    local tool build
    for tool in cc wayland-scanner pkg-config; do
        command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; return 1; }
    done
    pkg-config --exists wayland-client libsystemd || { echo "Missing development files: wayland-client, libsystemd" >&2; return 1; }
    build="$(mktemp -d)" || return 1
    # shellcheck disable=SC2046 # pkg-config output has to be split into words
    if wayland-scanner client-header "$HERE/helper/ext-idle-notify-v1.xml" "$build/ext-idle-notify-v1-client-protocol.h" &&
        wayland-scanner private-code "$HERE/helper/ext-idle-notify-v1.xml" "$build/ext-idle-notify-v1-protocol.c" &&
        cc -std=gnu11 -O2 -Wall -Wextra -I"$build" -o "$build/$ID-idle" \
            "$HERE/helper/$ID-idle.c" "$build/ext-idle-notify-v1-protocol.c" \
            $(pkg-config --cflags --libs wayland-client libsystemd) &&
        install -Dm755 "$build/$ID-idle" "$LIB_DIR/$ID-idle"; then
        rm -rf "$build"
        return 0
    fi
    rm -rf "$build"
    return 1
}

UPDATED=0
if [ -d "$INSTALL_DIR" ]; then
    echo "Updating existing installation..."
    kpackagetool6 --type=KWin/Script -u "$PKG"
    UPDATED=1
else
    echo "Installing..."
    kpackagetool6 --type=KWin/Script -i "$PKG"
fi

# The KWin script starts this oneshot service at login and whenever monitors
# change, to keep the monitor dropdown in the settings dialog current.
mkdir -p "$UNIT_DIR"
cat > "$UNIT_DIR/$UNIT" <<EOF
[Unit]
Description=Refresh the monitor list in the OLED Blackout settings

[Service]
Type=oneshot
ExecStart=-/usr/bin/env bash "${SYNC//%/%%}"
ExecStart=/usr/bin/env bash "${REFRESH//%/%%}"
EOF
systemctl --user daemon-reload

names=()
echo
echo "Connected outputs:"
while IFS='|' read -r name model mode; do
    [ -n "$name" ] || continue
    printf '  %-10s %-22s %s\n' "$name" "${model:-(unknown monitor)}" "${mode:-(no active mode)}"
    names+=("$name")
done < <(bash "$REFRESH" --list || true)
echo

current="$(output_names "$(kreadconfig6 --file kwinrc --group "Script-$ID" --key Outputs 2>/dev/null || true)")"
read -rp "Output name(s) of the OLED, comma-separated [${current:-none}]: " outputs
outputs="$(output_names "${outputs:-$current}")"
if [ -z "$outputs" ]; then
    echo "No output given. Run this script again and enter e.g. DP-1." >&2
    exit 1
fi

if [ "${#names[@]}" -gt 0 ]; then
    IFS=', ' read -ra chosen <<< "$outputs"
    for o in "${chosen[@]}"; do
        known=0
        for n in "${names[@]}"; do
            if [ "$n" = "$o" ]; then
                known=1
            fi
        done
        if [ "$known" -eq 0 ]; then
            echo "Warning: '$o' is not a connected output right now; it will only black out once an output with that name appears." >&2
        fi
    done
fi

current_t="$(kreadconfig6 --file kwinrc --group "Script-$ID" --key TimeoutSeconds 2>/dev/null || true)"
read -rp "Black out after how many seconds [${current_t:-60}]: " timeout
timeout="${timeout:-${current_t:-60}}"
if ! [[ "$timeout" =~ ^[0-9]+$ ]] || [ "$timeout" -lt 5 ]; then
    echo "Timeout must be a whole number of at least 5 seconds." >&2
    exit 1
fi

current_a="$(kreadconfig6 --file kwinrc --group "Script-$ID" --key AwayMinutes 2>/dev/null || true)"
read -rp "Black out when away (no input at all) after how many minutes, 0 = off [${current_a:-5}]: " away
away="${away:-${current_a:-5}}"
if ! [[ "$away" =~ ^[0-9]{1,3}$ ]] || [ "$((10#$away))" -gt 240 ]; then
    echo "The away time must be a whole number from 0 to 240 minutes." >&2
    exit 1
fi
away="$((10#$away))"

kwriteconfig6 --file kwinrc --group "Script-$ID" --key Outputs "$outputs"
kwriteconfig6 --file kwinrc --group "Script-$ID" --key TimeoutSeconds "$timeout"
kwriteconfig6 --file kwinrc --group "Script-$ID" --key AwayMinutes "$away"

# The script loads KWin's "Hide Cursor" effect while a monitor is black because
# the user is away. Make it hide after 1 s, unless the user configured it.
if [ "$(kreadconfig6 --file kwinrc --group Plugins --key hidecursorEnabled)" != "true" ] &&
    [ -z "$(kreadconfig6 --file kwinrc --group Effect-hidecursor --key InactivityDuration)" ]; then
    kwriteconfig6 --file kwinrc --group Effect-hidecursor --key InactivityDuration 1
fi

HELPER=0
if build_helper; then
    install -Dm644 "$HERE/helper/$IDLE_UNIT" "$UNIT_DIR/$IDLE_UNIT"
    printf 'AWAY_SECONDS=%s\n' "$((away * 60))" > "$LIB_DIR/idle.env"
    systemctl --user daemon-reload
    systemctl --user enable "$IDLE_UNIT"
    systemctl --user restart "$IDLE_UNIT"
    HELPER=1
else
    echo "Warning: the idle helper was not built, so blacking out when away will not work. Everything else does." >&2
fi

# Turn the script off and on again so KWin reloads it with the new settings.
kwriteconfig6 --file kwinrc --group Plugins --key "${ID}Enabled" false
"${KWIN_DBUS[@]}"
sleep 1
kwriteconfig6 --file kwinrc --group Plugins --key "${ID}Enabled" true
"${KWIN_DBUS[@]}"

echo
echo "Done: $outputs goes black after ${timeout} s without cursor or focus."
if [ "$HELPER" -eq 1 ] && [ "$away" -gt 0 ]; then
    echo "When you are away (no input) it goes black after ${away} min regardless of cursor and focus."
fi
echo "Settings: System Settings > Window Management > KWin Scripts > OLED Blackout."
if [ "$UPDATED" -eq 1 ]; then
    echo
    echo "Note: the new settings are active now, but KWin keeps the previously"
    echo "loaded script code cached. If the script files themselves changed, log"
    echo "out and back in for the new code to run."
fi
