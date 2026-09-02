# output let terraform print useful information after apply, like resource IDs

output "resource_group_name" {
  value = azurerm_resource_group.rg.name
}
output "vnet_id" {
  value = azurerm_virtual_network.vnet.id
}
output "subnet_aks_id" {
  value = azurerm_subnet.aks.id
}
output "subnet_ml_id" {
  value = azurerm_subnet.ml.id
}

output "subnet_postgresql_id" {
  value = azurerm_subnet.postgresql.id
}

# after terraform apply, these value will be displayed