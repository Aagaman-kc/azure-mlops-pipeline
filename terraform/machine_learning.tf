# create random string for unique name (key vault, storage account)
resource "random_string" "suffix" {
  length  = 6
  special = false
  upper   = false
}
# application insight for monitoring azure ml
resource "azurerm_application_insights" "appinsights" {
  name = "appi-${var.environment}"
  # can put things like appi-dev or appi-prod
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  application_type    = "web"
  # tell what type of application it is monitoring--web app

  lifecycle {
    ignore_changes = [workspace_id]
  }
}
# key vault to store secrets (azure ml requires it)
resource "azurerm_key_vault" "kv" {
  name                = "kv-${var.environment}-${random_string.suffix.result}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  # azure get proof of ownership and security boundary from tenant id
  # tenant id is like organization/accont environment
  # key vault need to know which azure org/identity it is part of
  sku_name = "standard"
  # key vault pricing/service tier....set standard
  purge_protection_enabled = false # for deletion control
}

# Storage Account for ML artifacts
resource "azurerm_storage_account" "mlstorage" {
  name                     = "stml${var.environment}${random_string.suffix.result}"
  location                 = azurerm_resource_group.rg.location
  resource_group_name      = azurerm_resource_group.rg.name
  account_tier             = "Standard"
  account_replication_type = "LRS" # local redundant storage
}

# Azure Machine Learning Workspace
resource "azurerm_machine_learning_workspace" "mlw" {
  name                    = "mlw-${var.environment}-v4"
  location                = azurerm_resource_group.rg.location
  resource_group_name     = azurerm_resource_group.rg.name
  application_insights_id = azurerm_application_insights.appinsights.id # using 3 resource i.e. 1. application insifh
  key_vault_id            = azurerm_key_vault.kv.id                     # 2. key vault
  storage_account_id      = azurerm_storage_account.mlstorage.id        # 3. ml_storage
  public_network_access_enabled = true


  identity {
    type = "SystemAssigned"
    # give ml workspace an azuremanaged-identity
    # give my ml workspace a identity so azure knows who it is
  }

  tags = {
    Environment = var.environment
  }
}