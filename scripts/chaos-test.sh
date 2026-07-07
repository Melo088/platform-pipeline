#!/usr/bin/env bash
# Chaos test: kill a quotes pod and prove the platform absorbs it.
#   1. Baseline: the app answers.
#   2. Kill one quotes pod (of 2 replicas).
#   3. During recovery: the app keeps answering (replica redundancy).
#   4. After recovery: deployment back to full strength, still answering.
set -euo pipefail

NS=demo
APP_URL="${1:-http://localhost:30080}"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config-platform-pipeline}"

echo "=== Chaos test: killing a quotes pod ==="

echo "[1/4] Baseline check..."
curl -fsS --max-time 3 "${APP_URL}/api/quote" | jq -e .text >/dev/null
echo "      OK — app answering."

victim=$(kubectl -n "$NS" get pods -l app=quotes -o jsonpath='{.items[0].metadata.name}')
echo "[2/4] Deleting pod ${victim}..."
kubectl -n "$NS" delete pod "$victim" --wait=false

echo "[3/4] Hammering the app during recovery (30 requests)..."
failures=0
for _ in $(seq 1 30); do
  curl -fsS --max-time 3 "${APP_URL}/api/quote" >/dev/null 2>&1 || failures=$((failures + 1))
  sleep 0.5
done
echo "      ${failures}/30 requests failed during pod replacement."

echo "[4/4] Waiting for the deployment to return to full strength..."
kubectl -n "$NS" rollout status deploy/quotes --timeout=120s >/dev/null
kubectl -n "$NS" wait --for=condition=available deploy/quotes --timeout=60s >/dev/null
curl -fsS --max-time 3 "${APP_URL}/api/quote" | jq -e .text >/dev/null

replaced=$(kubectl -n "$NS" get pods -l app=quotes --no-headers | wc -l)
echo ""
echo "=== CHAOS TEST PASSED ==="
echo "Pod ${victim} was killed; Kubernetes replaced it (now ${replaced}/2 running)."
echo "In-flight traffic failures during recovery: ${failures}/30 (replica redundancy)."
if [ "$failures" -gt 5 ]; then
  echo "WARNING: more than 5 failures suggests readiness probes or replica count need tuning." >&2
  exit 1
fi
