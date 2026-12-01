# Usage: deploy-reboot   (root)
# Reboot shortly after returning, so the caller's SSH session ends cleanly.
systemd-run --on-active=3s --unit=deploy-reboot-now systemctl reboot
