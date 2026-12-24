#!/bin/bash
# Usage: sudo ~/sleep-guard/install.sh          install or update
#        sudo ~/sleep-guard/install.sh test     same, and make the NEXT sleep a
#                                               20-second test (shuts down if unplugged)
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
src=$(dirname "$(readlink -f "$0")")
bash -n "$src/sleep-guard.sh"
install -Dm755 "$src/sleep-guard.sh" /etc/sleep-guard/sleep-guard.sh
[ -e /etc/sleep-guard/sleep-guard.conf ] ||
  printf 'MAX_SLEEP_HOURS=24\nMIN_CHECK_SEC=1800\nDRAIN_PER_HOUR=1\nMIN_BATTERY=5\n' > /etc/sleep-guard/sleep-guard.conf

# SteamOS updates wipe /etc except for listed paths.
mkdir -p /etc/atomic-update.conf.d
printf '/etc/sleep-guard/**\n' > /etc/atomic-update.conf.d/sleep-guard.conf

# If the script is ever missing or broken, use the stock sleep instead.
mkdir -p /etc/systemd/system/systemd-suspend.service.d
cat > /etc/systemd/system/systemd-suspend.service.d/sleep-guard.conf <<'UNIT'
[Service]
ExecStart=
ExecStart=/bin/bash -c 'f=/etc/sleep-guard/sleep-guard.sh; if [ -x "$$f" ] && bash -n "$$f"; then exec "$$f"; else exec /usr/lib/systemd/systemd-sleep suspend; fi'
TimeoutStartSec=infinity
UNIT
systemctl daemon-reload

rm -f /run/sleep-guard-test.conf
if [ "$1" = test ]; then
  printf 'MAX_SLEEP_HOURS=0.0056\nMIN_CHECK_SEC=10\n' > /run/sleep-guard-test.conf
  echo "TEST: the next sleep lasts 20 s, then shuts down if unplugged."
fi
echo "sleep-guard installed. Settings:"
cat /etc/sleep-guard/sleep-guard.conf
