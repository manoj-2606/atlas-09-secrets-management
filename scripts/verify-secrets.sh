#!/bin/bash
########################################
# Verify secrets are mounted in pod — Atlas-09
# kubectl exec to read mounted secret files
########################################
set -euo pipefail

echo "=== Atlas-09: Verify Secrets ==="

AKS_NAME="$1"
RG_NAME="$2"

# Get AKS credentials
az aks get-credentials \
  --resource-group "${RG_NAME}" \
  --name "${AKS_NAME}" \
  --overwrite-existing

# Get pod name
POD_NAME=$(kubectl get pod -n atlas-09 \
  -l app.kubernetes.io/name=atlas-platform \
  -o jsonpath='{.items[0].metadata.name}')

echo "Pod: ${POD_NAME}"
echo ""

# Verify each secret is mounted
SECRETS=("db-connection-string" "api-key" "app-secret")
PASS=0
FAIL=0

for SECRET in "${SECRETS[@]}"; do
  echo "--- Checking /mnt/secrets/${SECRET} ---"
  set +e
  VALUE=$(kubectl exec -n atlas-09 "${POD_NAME}" -- cat "/mnt/secrets/${SECRET}" 2>&1)
  EXIT_CODE=$?
  set -e

  if [ $EXIT_CODE -eq 0 ] && [ -n "$VALUE" ]; then
    # Show first 10 chars only (don't leak full secret in logs)
    PREVIEW="${VALUE:0:10}..."
    echo "  PASS ✓ — Mounted (preview: ${PREVIEW})"
    PASS=$((PASS + 1))
  else
    echo "  FAIL ✗ — Not mounted or empty"
    echo "  Error: ${VALUE}"
    FAIL=$((FAIL + 1))
  fi
  echo ""
done

echo "========================================"
echo "  SECRETS VERIFICATION: ${PASS} passed, ${FAIL} failed"
echo "========================================"

if [ $FAIL -gt 0 ]; then
  echo "ERROR: ${FAIL} secret(s) not mounted!"
  exit 1
fi

echo "=== All secrets verified ==="