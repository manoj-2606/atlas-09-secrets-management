#!/bin/bash
########################################
# Install CSI Secrets Store Driver + Azure Provider
# Atlas-09: Two separate Helm charts required
# Enables secret rotation polling (30s interval)
########################################
set -euo pipefail

echo "=== Atlas-09: Install CSI Secrets Store Driver ==="

AKS_NAME="$1"
RG_NAME="$2"

# Get AKS credentials
az aks get-credentials \
  --resource-group "${RG_NAME}" \
  --name "${AKS_NAME}" \
  --overwrite-existing

# --- Chart 1: Secrets Store CSI Driver ---
echo "--- Install secrets-store-csi-driver ---"
helm repo add secrets-store-csi-driver \
  https://kubernetes-sigs.github.io/secrets-store-csi-driver/charts
helm repo update

helm upgrade --install csi-secrets-store \
  secrets-store-csi-driver/secrets-store-csi-driver \
  --namespace kube-system \
  --set syncSecret.enabled=true \
  --set enableSecretRotation=true \
  --set rotationPollInterval=30s \
  --wait \
  --timeout 300s

# --- Chart 2: Azure Key Vault Provider ---
echo "--- Install csi-secrets-store-provider-azure ---"
helm repo add csi-secrets-store-provider-azure \
  https://azure.github.io/secrets-store-csi-driver-provider-azure/charts
helm repo update

helm upgrade --install csi-secrets-store \
  secrets-store-csi-driver/secrets-store-csi-driver \
  --namespace kube-system \
  --set syncSecret.enabled=true \
  --set enableSecretRotation=true \
  --set rotationPollInterval=30s \
  --set "tokenRequests[0].audience=api://AzureADTokenExchange" \
  --wait \
  --timeout 300s

# --- Verify ---
echo "--- Verify CSI driver pods ---"
kubectl get pods -n kube-system | grep secrets-store
kubectl wait --for=condition=Ready pods \
  -l app=secrets-store-csi-driver \
  -n kube-system \
  --timeout=120s

echo "=== CSI driver installed with rotation enabled (30s poll) ==="