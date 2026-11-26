########################################
# Azure Key Vault + Secrets + Access Policies
# Atlas-09: Secrets Management
########################################

data "azurerm_client_config" "current" {}

resource "azurerm_key_vault" "main" {
  name                       = "kv-atlas-09-${var.environment}"
  location                   = var.location
  resource_group_name        = module.infra.resource_group_name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  purge_protection_enabled   = false
  soft_delete_retention_days = 7

  # Allow Azure services to access Key Vault
  rbac_authorization_enabled = false

  tags = var.tags
}

# Access policy for the pipeline Service Principal
# Needs full CRUD to manage secrets via Terraform
resource "azurerm_key_vault_access_policy" "pipeline_sp" {
  key_vault_id = azurerm_key_vault.main.id
  tenant_id    = data.azurerm_client_config.current.tenant_id
  object_id    = data.azurerm_client_config.current.object_id

  secret_permissions = [
    "Get",
    "Set",
    "List",
    "Delete",
    "Purge",
    "Recover",
  ]
}

# Access policy for the Managed Identity (Workload Identity)
# Pod only needs to GET secrets — least privilege
resource "azurerm_key_vault_access_policy" "workload_identity" {
  key_vault_id = azurerm_key_vault.main.id
  tenant_id    = data.azurerm_client_config.current.tenant_id
  object_id    = azurerm_user_assigned_identity.workload.principal_id

  secret_permissions = [
    "Get",
  ]
}

# --- Secrets ---
resource "azurerm_key_vault_secret" "db_connection_string" {
  name         = "db-connection-string"
  value        = "Server=atlas-db.postgres.database.azure.com;Database=atlasdb;User=admin@atlas-db;Password=P@ssw0rd-Atlas09!"
  key_vault_id = azurerm_key_vault.main.id

  depends_on = [azurerm_key_vault_access_policy.pipeline_sp]

  tags = var.tags
}

resource "azurerm_key_vault_secret" "api_key" {
  name         = "api-key"
  value        = "atlas-09-api-key-f8a3b2c1d4e5"
  key_vault_id = azurerm_key_vault.main.id

  depends_on = [azurerm_key_vault_access_policy.pipeline_sp]

  tags = var.tags
}

resource "azurerm_key_vault_secret" "app_secret" {
  name         = "app-secret"
  value        = "atlas-09-app-secret-9k7m2n4p6q8r"
  key_vault_id = azurerm_key_vault.main.id

  depends_on = [azurerm_key_vault_access_policy.pipeline_sp]

  tags = var.tags
}