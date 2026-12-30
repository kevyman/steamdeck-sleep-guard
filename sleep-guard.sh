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
POWEROFF_WAIT=150   # seconds a clean shutdown may take before forcing it
RETRY_WAIT=5

RTC=/sys/class/rtc/rtc0/wakealarm
RTC_NOW=/sys/class/rtc/rtc0/since_epoch
BAT=/sys/class/power_supply/BAT1/capacity
AC=/sys/class/power_supply/ACAD/online
BACKLIGHT=/sys/class/backlight/amdgpu_bl0/brightness
POWER_STATE=/sys/power/state
HOOKS=/usr/lib/systemd/system-sleep
CONF=${SLEEP_GUARD_CONF:-/etc/sleep-guard/sleep-guard.conf}
TEST_CONF=/run/sleep-guard-test.conf
export SYSTEMD_SLEEP_ACTION=suspend
log() { logger -t sleep-guard -- "$*"; }

[ -r "$CONF" ] && . "$CONF"
# One-shot test settings: used for a single sleep, and gone after a reboot.
if [ -r "$TEST_CONF" ]; then
    . "$TEST_CONF"; rm -f "$TEST_CONF"
    log "TEST MODE for this sleep only"
fi
num() {  # name default: replace a non-numeric or zero setting
    [[ "${!1}" =~ ^[0-9]*\.?[0-9]+$ ]] && awk "BEGIN{exit !(${!1} > 0)}" && return
    log "bad setting $1='${!1}', using $2"; printf -v "$1" %s "$2"
}
num DRAIN_PER_HOUR 1; num MIN_CHECK_SEC 1800; num MAX_SLEEP_HOURS 24; num MIN_BATTERY 5

run_hooks() { for h in "$HOOKS"/*; do [ -x "$h" ] && "$h" "$1" suspend; done; }
frozen=0; hooked=0
cleanup() {
    echo 0 > "$RTC" 2>/dev/null
    [ "$hooked" = 1 ] && { run_hooks post; hooked=0; }
    [ "$frozen" = 1 ] && { systemctl thaw user.slice; frozen=0; }
}
trap cleanup EXIT

# The alarm runs on the RTC, which can differ from the system clock.
clock() { cat "$RTC_NOW" 2>/dev/null || date +%s; }
read_bat() {  # unreadable battery -> 100, so only the time deadline applies
    local b; b=$(cat "$BAT" 2>/dev/null)
    [[ "$b" =~ ^[0-9]+$ ]] || { log "battery unreadable"; b=100; }
    echo "$b"
}
confirm_bat() {  # the gauge can glitch low: believe a low value only if 3 reads agree
    local best b i
    best=$(read_bat)
    for i in 1 2; do
        [ "$best" -gt "$MIN_BATTERY" ] && break
        sleep 2; b=$(read_bat); [ "$b" -gt "$best" ] && best=$b
    done
    echo "$best"
}

power_off() {
    local light; light=$(cat "$BACKLIGHT" 2>/dev/null)
    echo 0 > "$BACKLIGHT" 2>/dev/null
    cleanup
    # Not "systemctl poweroff": logind refuses that while a suspend is in
    # progress, and it still is, because we are the suspend job.
    if systemctl start poweroff.target --job-mode=replace-irreversibly --no-block; then
        sleep "$POWEROFF_WAIT"
        log "clean shutdown is stuck, forcing it"
    else
        log "clean shutdown refused, forcing it"
    fi
    sync
    systemctl poweroff --force && sleep 30
    log "could not shut down; turning the screen back on"
    [[ "$light" =~ ^[1-9][0-9]*$ ]] || light=16000
    echo "$light" > "$BACKLIGHT" 2>/dev/null
    exit 1
}

MIN_BATTERY=${MIN_BATTERY%.*}; MIN_BATTERY=${MIN_BATTERY:-0}
MIN_CHECK_SEC=${MIN_CHECK_SEC%.*}; MIN_CHECK_SEC=${MIN_CHECK_SEC:-1}
max=$(awk "BEGIN{print int($MAX_SLEEP_HOURS*3600)}")
start=$(clock)
resleep=0
was_ac=$(cat "$AC" 2>/dev/null)   # charger state when last seen

systemctl freeze user.slice && frozen=1 || log "could not freeze apps; continuing"
run_hooks pre; hooked=1

while :; do
    now=$(clock); bat=$(read_bat)
    left=$(( start + max - now ))
    until_low=$(awk "BEGIN{print int(($bat - $MIN_BATTERY) / $DRAIN_PER_HOUR * 3600)}")
    wait=$(( left < until_low ? left : until_low ))
    [ "$wait" -lt "$MIN_CHECK_SEC" ] && wait=$MIN_CHECK_SEC
    alarm=$(( now + wait ))
    log "sleeping, battery ${bat}%, next check in $(( wait / 60 )) min"
    echo 0 > "$RTC" 2>/dev/null
    echo "$alarm" > "$RTC" 2>/dev/null || log "could not set wake alarm"

    sync
    # After a timer check nobody is there to notice a failed sleep, so retry.
    # On the first sleep a failure may be the user pressing power: don't.
    tries=1; [ "$resleep" = 1 ] && tries=3
    until echo mem > "$POWER_STATE"; do
        tries=$(( tries - 1 ))
        [ "$tries" -le 0 ] && { log "suspend failed"; exit 1; }
        log "suspend failed, retrying"; sleep "$RETRY_WAIT"
    done

    now=$(clock)
    echo 0 > "$RTC" 2>/dev/null

    # Woke before the alarm time = power button / user. Otherwise = our timer.
    if [ "$now" -lt $(( alarm - 2 )) ]; then
        log "normal wake after $(( (now - start) / 60 )) min asleep"
        exit 0
    fi

    resleep=1
    bat=$(confirm_bat); ac=$(cat "$AC" 2>/dev/null)
    if [ "$ac" = 1 ]; then
        start=$now; was_ac=1
        log "check: on charger, battery ${bat}%, back to sleep"
        continue
    fi
    # Unplugged some time since the last look, but we can't tell when: count the
    # deadline from now, so it never fires early. The battery limit still applies.
    if [ "$was_ac" = 1 ]; then
        start=$now; was_ac=0
        log "check: unplugged since last check, deadline restarts"
    fi
    elapsed=$(( now - start ))
    if [ "$elapsed" -ge "$max" ] || [ "$bat" -le "$MIN_BATTERY" ]; then
        log "shutting down: asleep $(( elapsed / 60 )) min, battery ${bat}%"
        power_off
    fi
    log "check: asleep $(( elapsed / 60 )) min, battery ${bat}%, back to sleep"
done
