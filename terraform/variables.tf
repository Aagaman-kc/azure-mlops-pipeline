variable "location" {
  description = "azure region where reaource will be created"
  type        = string
  default     = "southeastasia"
}
variable "environment" {
  description = "environment name (dev, test, prod)"
  type        = string
  default     = "dev"
}
variable "resource_group_name" {
  description = "name of resource group"
  type        = string
  default     = "rg-mlops-dev"

}
variable "vnet_name" {
  description = "Name of the virtual network"
  type        = string
  default     = "vnet-mlops-dev"

}
variable "vnet_address_space" {
  description = "address space for vnet"
  type        = list(string)
  default     = ["10.0.0.0/16"]
}
variable "subnet_aks_prefix" {
  description = "cidr block for aks subnet"
  type        = string
  default     = "10.0.1.0/24"
}
variable "subnet_ml_prefix" {
  description = "cidr block for azure ml subent"
  type        = string
  default     = "10.0.2.0/24"
}
variable "subnet_pg_prefix" {
  description = "cidr block for postgresql subnet"
  type        = string
  default     = "10.0.3.0/24"
}

# variable without default will be must be provided in terraform.tfvars or via cli
# in our case, resource_gropu_name and vnet_name have no default
# we choose 10.0.0.0/16 for vnet and carve 3 /24 subnets. (common pattern)