#!/usr/bin/env bash
# Fail fast, with useful messages, before `make up` starts changing things.
set -euo pipefail

missing=0
for tool in docker kind kubectl helm terraform git curl jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "MISSING: $tool" >&2
    missing=1
  fi
done

if ! docker info >/dev/null 2>&1; then
  cat >&2 <<'EOF'
Docker daemon is not reachable. On this machine:
  sudo systemctl enable --now docker
  sudo usermod -aG docker $USER            # takes effect at next login
  sudo setfacl -m u:$USER:rw /var/run/docker.sock   # takes effect immediately
EOF
  missing=1
fi

if [ "$missing" -ne 0 ]; then
  exit 1
fi
echo "All prerequisites OK."
