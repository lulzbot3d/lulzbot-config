#!/bin/bash
# Restart KlipperScreen to work around the Xorg memory growth.
# Skips the restart if the printer is busy or recently finished a print.

# Install it: 
# sudo chmod +x /home/pi/lulzbot-config/lulzbot-scripts/klipperscreen-restart.sh
# sudo crontab -e
# and add this line (without the leading #):
# 7 * * * * /home/pi/lulzbot-config/lulzbot-scripts/klipperscreen-restart.sh >/dev/null 2>&1
# 
# Check logs with:
# journalctl -t klipperscreen-restart

MOONRAKER="http://localhost:7125"
SERVICE="KlipperScreen"
MIN_UPTIME_HOURS=96      # only restart if KlipperScreen has been up this long
QUIET_HOURS=2            # skip if a print ended within this many hours

log() { logger -t klipperscreen-restart "$*"; echo "$*"; }

# 1. Has KlipperScreen been running long enough to bother?
pid=$(systemctl show -p MainPID --value "$SERVICE")
if [ -z "$pid" ] || [ "$pid" = "0" ]; then
    log "$SERVICE is not running, nothing to do"
    exit 0
fi
up_secs=$(ps -o etimes= -p "$pid" | tr -d ' ')
if [ "$up_secs" -lt $((MIN_UPTIME_HOURS * 3600)) ]; then
    exit 0
fi

# 2. Is the printer printing or paused right now?
state=$(curl -s -m 10 "$MOONRAKER/printer/objects/query?print_stats" |
    python3 -c 'import sys,json; print(json.load(sys.stdin)["result"]["status"]["print_stats"]["state"])' 2>/dev/null)
if [ -z "$state" ]; then
    log "Could not read printer state from Moonraker, skipping"
    exit 0
fi
if [ "$state" = "printing" ] || [ "$state" = "paused" ]; then
    log "Printer is $state, skipping"
    exit 0
fi

# 3. Did a print finish recently (or is a job still in progress)?
last_end=$(curl -s -m 10 "$MOONRAKER/server/history/list?limit=1&order=desc" |
    python3 -c '
import sys, json
jobs = json.load(sys.stdin)["result"]["jobs"]
if not jobs:
    print(0)
elif jobs[0].get("end_time") is None:
    print("running")
else:
    print(int(jobs[0]["end_time"]))
' 2>/dev/null)
if [ -z "$last_end" ]; then
    log "Could not read print history from Moonraker, skipping"
    exit 0
fi
if [ "$last_end" = "running" ]; then
    log "History shows a job in progress, skipping"
    exit 0
fi
now=$(date +%s)
if [ $((now - last_end)) -lt $((QUIET_HOURS * 3600)) ]; then
    log "A print finished less than $QUIET_HOURS hours ago, skipping"
    exit 0
fi

log "Restarting $SERVICE (up $((up_secs / 3600)) hours, printer state: $state)"
systemctl restart "$SERVICE"