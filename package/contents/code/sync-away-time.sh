#!/usr/bin/env bash
# Passes the "away" time from the script settings to the oledblackout-idle
# helper, which cannot read the settings itself because its service hides the
# home folder. Run by the oledblackout-refresh user service whenever the KWin
# script starts, and by install.sh.
set -euo pipefail

ID="oledblackout"
ENV_FILE="$HOME/.local/lib/$ID/idle.env"
UNIT="$ID-idle.service"

# Helper not installed (no compiler, or installed without install.sh).
[ -x "$HOME/.local/lib/$ID/$ID-idle" ] || exit 0

minutes="$(kreadconfig6 --file kwinrc --group "Script-$ID" --key AwayMinutes --default 5)"
if ! [[ "$minutes" =~ ^[0-9]{1,3}$ ]]; then
    minutes=5
fi
wanted="AWAY_SECONDS=$((10#$minutes * 60))"

if [ "$(cat "$ENV_FILE" 2>/dev/null || true)" != "$wanted" ]; then
    printf '%s\n' "$wanted" > "$ENV_FILE"
    systemctl --user restart "$UNIT"
fi
