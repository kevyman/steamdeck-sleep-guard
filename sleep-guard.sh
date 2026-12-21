#!/bin/bash
# sleep-guard: replaces the ExecStart of systemd-suspend.service.
# Keeps user apps (Steam) frozen for the whole sleep. Sets one RTC alarm for
# when a shutdown could be needed (24h deadline, or battery projected to hit
# MIN_BATTERY at a pessimistic drain rate), so wakes are rare. Each wake pops
# the speaker amp (hardware), so fewer wakes = fewer beeps.
DRAIN_PER_HOUR=1
MIN_CHECK_SEC=1800
MAX_SLEEP_HOURS=24
MIN_BATTERY=5
[ -r /etc/sleep-guard/sleep-guard.conf ] && . /etc/sleep-guard/sleep-guard.conf

RTC=/sys/class/rtc/rtc0/wakealarm
BAT=/sys/class/power_supply/BAT1/capacity
AC=/sys/class/power_supply/ACAD/online
HOOKS=/usr/lib/systemd/system-sleep
export SYSTEMD_SLEEP_ACTION=suspend
log() { logger -t sleep-guard -- "$*"; }

run_hooks() { for h in "$HOOKS"/*; do [ -x "$h" ] && "$h" "$1" suspend; done; }
frozen=0; hooked=0
cleanup() {
    echo 0 > "$RTC" 2>/dev/null
    [ "$hooked" = 1 ] && { run_hooks post; hooked=0; }
    [ "$frozen" = 1 ] && { systemctl thaw user.slice; frozen=0; }
}
read_bat() {  # unreadable battery -> 100, so only the 24h deadline applies
    local b; b=$(cat "$BAT" 2>/dev/null)
    [[ "$b" =~ ^[0-9]+$ ]] || { log "battery unreadable"; b=100; }
    echo "$b"
}
trap cleanup EXIT

max=$(awk "BEGIN{print int($MAX_SLEEP_HOURS*3600)}")
start=$(date +%s)

systemctl freeze user.slice && frozen=1 || log "could not freeze apps; continuing"
run_hooks pre; hooked=1

while :; do
    now=$(date +%s); bat=$(read_bat)
    left=$(( start + max - now ))
    until_low=$(awk "BEGIN{print int(($bat - $MIN_BATTERY) / $DRAIN_PER_HOUR * 3600)}")
    wait=$(( left < until_low ? left : until_low ))
    [ "$wait" -lt "$MIN_CHECK_SEC" ] && wait=$MIN_CHECK_SEC
    alarm=$(( now + wait ))
    log "sleeping, battery ${bat}%, next check in $(( wait / 60 )) min"
    echo 0 > "$RTC" 2>/dev/null
    echo "$alarm" > "$RTC" 2>/dev/null || log "could not set wake alarm"

    sync
    if ! echo mem > /sys/power/state; then
        log "suspend failed"
        exit 1
    fi

    now=$(date +%s)
    echo 0 > "$RTC" 2>/dev/null

    # Woke before the alarm time = power button / user. Otherwise = our timer.
    if [ "$now" -lt $(( alarm - 5 )) ]; then
        log "normal wake after $(( (now - start) / 60 )) min asleep"
        exit 0
    fi

    bat=$(read_bat); ac=$(cat "$AC" 2>/dev/null)
    if [ "$ac" = 1 ]; then
        start=$now
        log "check: on charger, battery ${bat}%, back to sleep"
        continue
    fi
    elapsed=$(( now - start ))
    if [ "$elapsed" -ge "$max" ] || [ "$bat" -le "$MIN_BATTERY" ]; then
        log "shutting down: asleep $(( elapsed / 60 )) min, battery ${bat}%"
        echo 0 > /sys/class/backlight/amdgpu_bl0/brightness 2>/dev/null
        cleanup
        systemctl poweroff --no-block
        sleep 120
        exit 0
    fi
    log "check: asleep $(( elapsed / 60 )) min, battery ${bat}%, back to sleep"
done
