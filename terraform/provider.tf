terraform {
  required_version = ">= 1.0" # we are using terraform 1.0 or later
  required_providers {
    azurerm={
        source = "hashicorp/azurerm"
        version = "~> 3.0"
    }
  }
}

provider "azurerm" {
  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }
}
# provider ''azurerm'' tell terraform to connect your azure account so it can create and manage azure resources
# feature{} is a mandatory block for azure provider to customize global behavior which must be present even if its empty 

data "azurerm_client_config" "current" {}
# dynamically get details about szure account currently running terraform, such as Tenant id, Subscription ID and Object ID. We can reference these IDs in resources like Azure Ket vault without hardcoding them.Its like "Who am I in azure?"
