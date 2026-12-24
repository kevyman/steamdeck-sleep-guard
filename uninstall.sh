#!/bin/bash
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
rm -rf /etc/sleep-guard /etc/systemd/system/systemd-suspend.service.d/sleep-guard.conf \
       /etc/atomic-update.conf.d/sleep-guard.conf /run/sleep-guard-test.conf
rmdir /etc/systemd/system/systemd-suspend.service.d 2>/dev/null
systemctl daemon-reload
echo "sleep-guard removed; normal sleep restored."
