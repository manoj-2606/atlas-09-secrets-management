########################################
# Workload Identity — Managed Identity + Federated Credential
# Atlas-09: Pod authenticates to Key Vault without stored credentials
########################################

resource "azurerm_user_assigned_identity" "workload" {
  name                = "id-atlas-09-workload-${var.environment}"
  location            = var.location
  resource_group_name = module.infra.resource_group_name

  tags = var.tags
}

# Federated credential links K8s Service Account → Azure Managed Identity
# When a pod uses this SA, AKS issues an OIDC token that Azure AD
# validates against this federation — zero stored credentials
resource "azurerm_federated_identity_credential" "workload" {
  name                = "fic-atlas-09-workload"
  resource_group_name = module.infra.resource_group_name
  parent_id           = azurerm_user_assigned_identity.workload.id

  # Must match exactly: system:serviceaccount:<namespace>:<sa-name>
  subject  = "system:serviceaccount:atlas-09:atlas-platform-sa"
  issuer   = module.infra.aks_oidc_issuer_url
  audience = ["api://AzureADTokenExchange"]
}