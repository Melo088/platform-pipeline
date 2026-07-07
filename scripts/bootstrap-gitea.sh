#!/usr/bin/env bash
# Idempotently prepares Gitea: admin user, repo, initial push, Jenkins webhook.
set -euo pipefail

GITEA_URL="http://localhost:3000"
GITEA_USER="${GITEA_USER:-platform}"
GITEA_PASSWORD="${GITEA_PASSWORD:-platform-demo-1}"
REPO="platform-pipeline"
COMPOSE="docker compose -f ci/docker-compose.yml"

echo "Waiting for Gitea to answer on ${GITEA_URL} ..."
for _ in $(seq 1 60); do
  curl -fsS "${GITEA_URL}/api/healthz" >/dev/null 2>&1 && break
  sleep 2
done
curl -fsS "${GITEA_URL}/api/healthz" >/dev/null

# Admin user (idempotent: creation fails harmlessly if it already exists).
$COMPOSE exec -T -u git gitea gitea admin user create \
  --admin --username "$GITEA_USER" --password "$GITEA_PASSWORD" \
  --email platform@example.local --must-change-password=false \
  2>/dev/null || echo "Gitea user ${GITEA_USER} already exists."

auth=(-u "${GITEA_USER}:${GITEA_PASSWORD}")

# Public repo => ArgoCD needs no credentials to pull it.
if ! curl -fsS "${auth[@]}" "${GITEA_URL}/api/v1/repos/${GITEA_USER}/${REPO}" >/dev/null 2>&1; then
  curl -fsS "${auth[@]}" -X POST "${GITEA_URL}/api/v1/user/repos" \
    -H 'Content-Type: application/json' \
    -d "{\"name\":\"${REPO}\",\"private\":false,\"default_branch\":\"main\"}" >/dev/null
  echo "Created repo ${GITEA_USER}/${REPO}."
fi

echo "Pushing current checkout to Gitea..."
git push --force "http://${GITEA_USER}:${GITEA_PASSWORD}@localhost:3000/${GITEA_USER}/${REPO}.git" HEAD:main

# Webhook -> Jenkins' git notifyCommit endpoint (triggers an immediate poll,
# which respects the deploy/ excluded region, so release commits don't loop).
hook_target="http://jenkins:8080/git/notifyCommit?url=http://gitea:3000/${GITEA_USER}/${REPO}.git"
existing=$(curl -fsS "${auth[@]}" "${GITEA_URL}/api/v1/repos/${GITEA_USER}/${REPO}/hooks" | jq -r '.[].config.url' || true)
if ! grep -qF "$hook_target" <<<"$existing"; then
  curl -fsS "${auth[@]}" -X POST "${GITEA_URL}/api/v1/repos/${GITEA_USER}/${REPO}/hooks" \
    -H 'Content-Type: application/json' \
    -d "{\"type\":\"gitea\",\"active\":true,\"events\":[\"push\"],\"config\":{\"url\":\"${hook_target}\",\"content_type\":\"json\"}}" >/dev/null
  echo "Registered Jenkins webhook."
fi

echo "Gitea ready: ${GITEA_URL}/${GITEA_USER}/${REPO}"
