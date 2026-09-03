resource "azurerm_kubernetes_cluster" "aks" {
  name                = "aks-${var.environment}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  dns_prefix          = "aks${var.environment}"

   oidc_issuer_enabled = true  

  default_node_pool {
    name                = "default"
    node_count          = 1
    vm_size             = "Standard_B2s_v2"
    vnet_subnet_id      = azurerm_subnet.aks.id
    enable_auto_scaling = true
    min_count           = 1
    max_count           = 1
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin = "azure"
    # Use Azure's networking system for the Kubernetes cluster.
    network_policy = "calico"
    # Calico controls which pods/services are allowed to communicate with each other.
    service_cidr      = "10.1.0.0/16"
    dns_service_ip    = "10.1.0.10"
  }

  tags = {
    Environment = var.environment
  }
}