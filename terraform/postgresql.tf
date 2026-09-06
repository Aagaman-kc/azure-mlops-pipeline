# Generate a random password for the PostgreSQL admin
resource "random_password" "pg_password" {
  length           = 16
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

# Private DNS zone required for PostgreSQL Flexible Server private access
resource "azurerm_private_dns_zone" "pg_dns" {
  name                = "privatelink.postgres.database.azure.com"
  resource_group_name = azurerm_resource_group.rg.name
}

# Link the private DNS zone to our VNet
resource "azurerm_private_dns_zone_virtual_network_link" "pg_dns_link" {
  name                  = "pgvnetlink"
  private_dns_zone_name = azurerm_private_dns_zone.pg_dns.name
  virtual_network_id    = azurerm_virtual_network.vnet.id
  resource_group_name   = azurerm_resource_group.rg.name
}

# PostgreSQL Flexible Server (free tier SKU)
resource "azurerm_postgresql_flexible_server" "pg" {
  name                   = "pg-${var.environment}-${random_string.suffix.result}"
  location               = azurerm_resource_group.rg.location
  resource_group_name    = azurerm_resource_group.rg.name
  administrator_login    = "psqladmin"
  administrator_password = random_password.pg_password.result

  sku_name   = "B_Standard_B1ms" # Free tier eligible
  version    = "14"
  storage_mb = 32768

  delegated_subnet_id = azurerm_subnet.postgresql.id
  private_dns_zone_id = azurerm_private_dns_zone.pg_dns.id

  public_network_access_enabled = false


  lifecycle {
    ignore_changes = [zone]
  }

  tags = {
    Environment = var.environment
  }
}