resource "azurerm_container_registry" "acr" {
  name                = "acr${var.environment}${random_string.suffix.result}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  sku                 = "Basic"
  admin_enabled       = false   # We'll use managed identity later

  tags = {
    Environment = var.environment
  }
}