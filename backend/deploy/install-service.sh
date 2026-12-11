#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
unit_source="$repo_root/backend/deploy/euee-prep-api.service"
unit_target="/etc/systemd/system/euee-prep-api.service"
env_file="$repo_root/backend/.env"

if [[ ! -f "$env_file" ]]; then
  echo "Missing backend/.env. Configure the backend environment before installing the service." >&2
  exit 1
fi

chmod 600 "$env_file"
install -o root -g root -m 0644 "$unit_source" "$unit_target"
systemctl daemon-reload
systemctl enable --now euee-prep-api.service
systemctl --no-pager --full status euee-prep-api.service

echo
echo "Health check: curl --fail http://127.0.0.1:3000/health"
echo "Logs: journalctl -u euee-prep-api.service -f"
