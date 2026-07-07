#!/usr/bin/env bash
# Idempotently prepares SonarQube: rotate the default admin password, mint an
# analysis token for Jenkins (stored in ci/.env), register the quality-gate
# webhook back to Jenkins.
set -euo pipefail

SONAR_URL="http://localhost:9000"
SONAR_ADMIN_PASSWORD="${SONAR_ADMIN_PASSWORD:-SonarDemo-2026}"
ENV_FILE="ci/.env"

echo "Waiting for SonarQube on ${SONAR_URL} (first boot takes a minute or two)..."
for _ in $(seq 1 120); do
  status=$(curl -fsS "${SONAR_URL}/api/system/status" 2>/dev/null | jq -r .status || true)
  [ "$status" = "UP" ] && break
  sleep 3
done
[ "$status" = "UP" ] || { echo "SonarQube did not come up" >&2; exit 1; }

# Rotate default credentials (idempotent: first invocation uses admin/admin).
if curl -fsS -u admin:admin "${SONAR_URL}/api/system/ping" >/dev/null 2>&1; then
  curl -fsS -u admin:admin -X POST \
    "${SONAR_URL}/api/users/change_password?login=admin&previousPassword=admin&password=${SONAR_ADMIN_PASSWORD}" >/dev/null
  echo "Rotated SonarQube admin password."
fi
auth=(-u "admin:${SONAR_ADMIN_PASSWORD}")

# Fresh token for Jenkins each run (revoke-then-create keeps it idempotent).
curl -fsS "${auth[@]}" -X POST "${SONAR_URL}/api/user_tokens/revoke?name=jenkins" >/dev/null || true
token=$(curl -fsS "${auth[@]}" -X POST "${SONAR_URL}/api/user_tokens/generate?name=jenkins" | jq -r .token)
[ -n "$token" ] && [ "$token" != "null" ]

# Persist for docker compose (jenkins reads SONAR_TOKEN via JCasC).
touch "$ENV_FILE"
grep -v '^SONAR_TOKEN=' "$ENV_FILE" > "${ENV_FILE}.tmp" || true
echo "SONAR_TOKEN=${token}" >> "${ENV_FILE}.tmp"
mv "${ENV_FILE}.tmp" "$ENV_FILE"
echo "Wrote SONAR_TOKEN to ${ENV_FILE}."

# Webhook so waitForQualityGate() in the Jenkinsfile gets its callback.
hook="http://jenkins:8080/sonarqube-webhook/"
existing=$(curl -fsS "${auth[@]}" "${SONAR_URL}/api/webhooks/list" | jq -r '.webhooks[].url' || true)
if ! grep -qF "$hook" <<<"$existing"; then
  curl -fsS "${auth[@]}" -X POST \
    "${SONAR_URL}/api/webhooks/create?name=jenkins&url=$(printf %s "$hook" | jq -sRr @uri)" >/dev/null
  echo "Registered Jenkins quality-gate webhook."
fi

echo "SonarQube ready: ${SONAR_URL} (admin/${SONAR_ADMIN_PASSWORD})"
