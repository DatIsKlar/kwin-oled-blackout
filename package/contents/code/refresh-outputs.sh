#!/usr/bin/env bash
# Fills the monitor dropdown of the OLED Blackout settings dialog with the
# monitors that are connected right now, each with its make, model and current
# mode. The KWin script runs this through the oledblackout-refresh systemd user
# service at login and whenever a monitor is plugged in, unplugged or changes
# mode; install.sh runs it as well.
#
# A saved setting that was picked from the dropdown ("DP-2 - ASUS ... @ 300 Hz")
# is relabelled to match, so the settings field does not show a stale mode.
#
# With --list it also prints one "name|model|mode" line per connected output.
set -euo pipefail

ID="oledblackout"
CONTENTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UI="$CONTENTS/ui/config.ui"

# Prints "name|resolution @ refresh rate" for every output. The current mode is
# the one kscreen-doctor marks with "*", e.g. "9:2560x1440@300.00*".
list_outputs() {
    kscreen-doctor -o | sed 's/\x1b\[[0-9;]*m//g' | awk '
        function flush() {
            if (name != "")
                print name "|" mode
        }
        $1 == "Output:" { flush(); name = $3; mode = "" }
        $1 == "Modes:" {
            for (i = 2; i <= NF; i++) {
                if ($i ~ /\*/) {
                    m = $i
                    sub(/^[0-9]+:/, "", m)
                    gsub(/[*!]/, "", m)
                    split(m, p, "@")
                    mode = p[1] " @ " (p[2] + 0) " Hz"
                }
            }
        }
        END { flush() }'
}

# Prints make and model of the monitor on output $1 (e.g. "Brand Model"),
# read from the EDID the monitor reports, or nothing if that is unavailable.
monitor_model() {
    local dir
    for dir in /sys/class/drm/card*-"$1"; do
        [ -r "$dir/edid" ] || continue
        [ "$(cat "$dir/status" 2>/dev/null)" = "connected" ] || continue
        od -An -v -tu1 "$dir/edid" | tr -s ' \n' ' ' | awk '{
            if (NF < 128)
                exit
            # Bytes 8-9: three-letter manufacturer code, 5 bits per letter.
            code = sprintf("%c%c%c", int($9 / 4) % 32 + 64, ($9 % 4) * 8 + int($10 / 32) + 64, $10 % 32 + 64)
            brand["ACR"] = "Acer"; brand["AOC"] = "AOC"; brand["AUS"] = "ASUS"
            brand["BNQ"] = "BenQ"; brand["DEL"] = "Dell"; brand["GBT"] = "Gigabyte"
            brand["GSM"] = "LG"; brand["HPN"] = "HP"; brand["HWP"] = "HP"
            brand["LEN"] = "Lenovo"; brand["MSI"] = "MSI"; brand["PHL"] = "Philips"
            brand["SAM"] = "Samsung"; brand["SNY"] = "Sony"; brand["VSC"] = "ViewSonic"
            vendor = (code in brand) ? brand[code] : code
            # Four 18-byte descriptors from byte 54; type 0xFC holds the model name.
            model = ""
            for (k = 0; k < 4; k++) {
                o = 55 + 18 * k
                if ($(o) == 0 && $(o + 1) == 0 && $(o + 2) == 0 && $(o + 3) == 252) {
                    for (j = o + 5; j < o + 18; j++) {
                        if ($(j) == 10)
                            break
                        if ($(j) >= 32 && $(j) < 127)
                            model = model sprintf("%c", $(j))
                    }
                }
            }
            gsub(/,/, " ", model)
            gsub(/^ +| +$/, "", model)
            if (model == "")
                print vendor
            else if (index(toupper(model), toupper(vendor)) == 1)
                print model
            else
                print vendor " " model
        }'
        return 0
    done
}

# Fails (and leaves the current list alone) if kscreen-doctor is unavailable.
rows="$(list_outputs | while IFS='|' read -r name mode; do
    [ -n "$name" ] || continue
    printf '%s|%s|%s\n' "$name" "$(monitor_model "$name" || true)" "$mode"
done)"

if [ "${1:-}" = "--list" ] && [ -n "$rows" ]; then
    printf '%s\n' "$rows"
fi

# A momentary empty result (e.g. all monitors asleep) keeps the old list.
[ -n "$rows" ] || exit 0

if ! grep -q OUTPUT_ITEMS_BEGIN "$UI" 2>/dev/null; then
    echo "refresh-outputs: $UI has no OUTPUT_ITEMS markers; reinstall with install.sh" >&2
    exit 1
fi

declare -A labels
ITEMS="$(mktemp)"
NEW_UI="$(mktemp "$UI.XXXXXX")"
trap 'rm -f "$ITEMS" "$NEW_UI"' EXIT

while IFS='|' read -r name model mode; do
    label="$name${model:+ - $model}${mode:+ - $mode}"
    labels["$name"]="$label"
    label="$(printf '%s' "$label" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
    {
        echo '          <item>'
        echo '            <property name="text">'
        # No notr="true" here: the settings dialog retranslates the form after
        # loading it, and that step blanks combo box items marked as such.
        echo "              <string>$label</string>"
        echo '            </property>'
        echo '          </item>'
    } >> "$ITEMS"
done <<< "$rows"

# Replace everything between the two marker comments with the new items.
awk -v items="$ITEMS" '
    /OUTPUT_ITEMS_END/ { skip = 0 }
    !skip { print }
    /OUTPUT_ITEMS_BEGIN/ { while ((getline line < items) > 0) print line; skip = 1 }' "$UI" > "$NEW_UI"

if ! cmp -s "$NEW_UI" "$UI"; then
    chmod --reference="$UI" "$NEW_UI"
    mv "$NEW_UI" "$UI"
fi

# Relabel saved entries that came from the dropdown (they contain " - ").
# Entries typed as bare names, and monitors not connected now, stay as they are.
saved="$(kreadconfig6 --file kwinrc --group "Script-$ID" --key Outputs 2>/dev/null || true)"
if [[ "$saved" == *" - "* ]]; then
    updated=""
    IFS=',' read -ra entries <<< "$saved"
    for entry in "${entries[@]}"; do
        entry="$(printf '%s' "$entry" | sed 's/^ *//; s/ *$//')"
        [ -n "$entry" ] || continue
        name="${entry%% *}"
        if [[ "$entry" == *" - "* ]] && [ -n "${labels[$name]:-}" ]; then
            entry="${labels[$name]}"
        fi
        updated="${updated:+$updated, }$entry"
    done
    if [ "$updated" != "$saved" ]; then
        kwriteconfig6 --file kwinrc --group "Script-$ID" --key Outputs "$updated"
    fi
fi
