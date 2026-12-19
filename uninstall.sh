#!/usr/bin/env bash
# Removes the OLED Blackout KWin script and its settings.
set -euo pipefail

ID="oledblackout"

kwriteconfig6 --file kwinrc --group Plugins --key "${ID}Enabled" false
dbus-send --session --type=method_call --dest=org.kde.KWin /KWin org.kde.KWin.reconfigure
kpackagetool6 --type=KWin/Script -r "$ID" || true
systemctl --user disable --now "$ID-idle.service" || true
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$ID-idle.service"
rm -rf "$HOME/.local/lib/$ID"
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$ID-refresh.service"
systemctl --user daemon-reload || true
kwriteconfig6 --file kwinrc --group Plugins --key "${ID}Enabled" --delete
kwriteconfig6 --file kwinrc --group "Script-$ID" --key Outputs --delete
kwriteconfig6 --file kwinrc --group "Script-$ID" --key TimeoutSeconds --delete
kwriteconfig6 --file kwinrc --group "Script-$ID" --key AwayMinutes --delete
kwriteconfig6 --file kwinrc --group "Script-$ID" --key Debug --delete
if [ "$(kreadconfig6 --file kwinrc --group Plugins --key hidecursorEnabled)" != "true" ] &&
    [ "$(kreadconfig6 --file kwinrc --group Effect-hidecursor --key InactivityDuration)" = "1" ]; then
    kwriteconfig6 --file kwinrc --group Effect-hidecursor --key InactivityDuration --delete
fi

echo "OLED Blackout removed."
