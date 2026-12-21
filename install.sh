#!/bin/bash
# Usage: sudo ~/sleep-guard/install.sh          (normal: check 4h, off at 24h or <15%)
#        sudo ~/sleep-guard/install.sh test     (test: one wake at ~20 s, then off if unplugged)
set -e
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
src=$(dirname "$(readlink -f "$0")")
install -Dm755 "$src/sleep-guard.sh" /etc/sleep-guard/sleep-guard.sh
if [ "$1" = test ]; then
  printf 'MAX_SLEEP_HOURS=0.0056\nMIN_CHECK_SEC=10\nDRAIN_PER_HOUR=1\nMIN_BATTERY=15\n' > /etc/sleep-guard/sleep-guard.conf
else
  printf 'MAX_SLEEP_HOURS=24\nMIN_CHECK_SEC=1800\nDRAIN_PER_HOUR=1\nMIN_BATTERY=5\n' > /etc/sleep-guard/sleep-guard.conf
fi
mkdir -p /etc/systemd/system/systemd-suspend.service.d
printf '[Service]\nExecStart=\nExecStart=/etc/sleep-guard/sleep-guard.sh\nTimeoutStartSec=infinity\n' \
  > /etc/systemd/system/systemd-suspend.service.d/sleep-guard.conf
systemctl daemon-reload
echo "sleep-guard installed ($( [ "$1" = test ] && echo TEST || echo normal ) mode):"
cat /etc/sleep-guard/sleep-guard.conf
