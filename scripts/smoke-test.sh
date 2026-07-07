#!/usr/bin/env bash
# Post-deploy smoke test: the same check the Jenkins health gate runs.
# Usage: smoke-test.sh [base_url] [attempts]
set -euo pipefail

BASE_URL="${1:-http://localhost:30080}"
ATTEMPTS="${2:-10}"

for i in $(seq 1 "$ATTEMPTS"); do
  if curl -fsS --max-time 3 "${BASE_URL}/healthz" >/dev/null \
     && curl -fsS --max-time 3 "${BASE_URL}/api/quote" | jq -e '.text and .author' >/dev/null; then
    echo "Smoke test PASSED against ${BASE_URL} (attempt ${i})."
    exit 0
  fi
  sleep 5
done

echo "Smoke test FAILED against ${BASE_URL} after ${ATTEMPTS} attempts." >&2
exit 1
