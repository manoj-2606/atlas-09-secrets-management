########################################
# Outputs — Atlas-09
# Used by downstream pipeline stages
########################################

output "resource_group_name" {
  description = "Name of the resource group"
  value       = module.infra.resource_group_name
}

output "acr_login_server" {
  description = "ACR login server URL"
  value       = module.infra.acr_login_server
}

output "acr_name" {
  description = "ACR name"
  value       = module.infra.acr_name
}

output "aks_cluster_name" {
  description = "AKS cluster name"
  value       = module.infra.aks_cluster_name
}

output "keyvault_name" {
  description = "Key Vault name"
  value       = azurerm_key_vault.main.name
}

output "keyvault_uri" {
  description = "Key Vault URI"
  value       = azurerm_key_vault.main.vault_uri
}

output "identity_client_id" {
  description = "Managed Identity client ID for Workload Identity"
  value       = azurerm_user_assigned_identity.workload.client_id
}

output "aks_oidc_issuer_url" {
  description = "AKS OIDC issuer URL"
  value       = module.infra.aks_oidc_issuer_url
}

output "tenant_id" {
  description = "Azure AD tenant ID"
  value       = data.azurerm_client_config.current.tenant_id
}