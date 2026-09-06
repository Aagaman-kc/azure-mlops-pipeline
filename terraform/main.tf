# Resource Group: logical container for all resources
# parent container
resource "azurerm_resource_group" "rg" {
  name     = var.resource_group_name
  location = var.location

  tags = {
    Environment = var.environment
    project     = "azure-mlops-pipeline"
  }
}
# azure_resource_group create container where every resource you buiold (like network,database and VM's) resides to help manage, monitor and  delete together





# virtual network: the isolated network where all resource will reside
resource "azurerm_virtual_network" "vnet" {
  name     = var.vnet_name
  location = azurerm_resource_group.rg.location
  # implicit dependency: create resource group first
  resource_group_name = azurerm_resource_group.rg.name
  address_space       = var.vnet_address_space

  tags = {
    Environment = var.environment
  }
}
# tag help organize and track resources
# Creates an isolated private network inside the resource group for secure resource communication



# Subnet for AKS cluster
resource "azurerm_subnet" "aks" {
  name                 = "aks-subnet"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_aks_prefix]
}

# subnet for azure machine learning
resource "azurerm_subnet" "ml" {
  name                 = "ml-subnet"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_ml_prefix]
}

# subent for azure postgresql database
resource "azurerm_subnet" "postgresql" {
  name                 = "postgresql-subnet"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_pg_prefix]

  delegation {
    name = "fs"
    service_delegation {
      name = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action"
      ]
    }
  }
}
# delegation is telling azure " this subnet is reserve for this specific azure service"
# service_delegation refers to which service?
# microsoft.dbforpostfesql/flexibleservers - azure db for postgresql flexible server
# action - what is the service allowed to do with the subnet
# subnets/join/action - postgresql is allowed to join/use this subnet
