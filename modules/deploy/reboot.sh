#!/usr/bin/env bash
set -euo pipefail
# Usage: sudo deploy-reboot
# Reboots in 3 seconds, so the SSH session of the caller ends cleanly.

systemd-run --on-active=3s --unit=deploy-reboot-now systemctl reboot
