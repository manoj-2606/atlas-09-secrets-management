#!/bin/bash
########################################
# Deploy app via Helm — Atlas-09
# Sets Key Vault + Workload Identity values
# Mounts secrets as volume (not env vars)
########################################
set -euo pipefail

echo "=== Atlas-09: Deploy App ==="

AKS_NAME="$1"
RG_NAME="$2"
ACR_SERVER="$3"
BUILD_ID="$4"
KV_NAME="$5"
TENANT_ID="$6"
IDENTITY_CLIENT_ID="$7"

# Get AKS credentials
az aks get-credentials \
  --resource-group "${RG_NAME}" \
  --name "${AKS_NAME}" \
  --overwrite-existing

SELF_DIR="${BUILD_SOURCESDIRECTORY}"

echo "--- Helm deploy ---"
helm upgrade --install atlas-platform "${SELF_DIR}/charts/atlas-platform" \
  --namespace atlas-09 \
  --create-namespace \
  --set image.repository="${ACR_SERVER}/atlas-platform-app" \
  --set image.tag="${BUILD_ID}" \
  --set secretProvider.keyvaultName="${KV_NAME}" \
  --set secretProvider.tenantId="${TENANT_ID}" \
  --set secretProvider.clientId="${IDENTITY_CLIENT_ID}" \
  --wait \
  --timeout 300s

echo "--- Verify deployment ---"
kubectl get pods -n atlas-09
kubectl get svc -n atlas-09
kubectl get secretproviderclass -n atlas-09

echo "=== App deployed with secrets volume mount ==="