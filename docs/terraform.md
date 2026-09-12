# Terraform - Azure MLOps Networking Infrastructure

## Overview

Provisioned the networking foundation for an Azure MLOps pipeline using Terraform. This is the first phase of a larger DevOps/MLOps portfolio project targeting cloud engineering roles.

## What Was Built

```
Resource Group: rg-mlops-dev (Southeast Asia)
└── Virtual Network: vnet-mlops-dev (10.0.0.0/16)
    ├── aks-subnet         10.0.1.0/24  → Azure Kubernetes Service
    ├── ml-subnet          10.0.2.0/24  → Azure Machine Learning
    └── postgresql-subnet  10.0.3.0/24  → Azure Database for PostgreSQL
```

**5 resources created** via Terraform, all destroyed cleanly after validation.

## File Breakdown

### `provider.tf`
- Configures AzureRM provider (~> 3.0)
- Requires Terraform >= 1.0
- Disables `prevent_deletion_if_contains_resources` for clean teardown during dev

### `variables.tf`
- Defines all input variables with defaults
- `resource_group_name` defaults to `rg-mlops-dev`, `vnet_name` defaults to `vnet-mlops-dev` (added for CI — previously required `terraform.tfvars`)
- Location defaults to `southeastasia` (required for Azure for Students subscription)
- CIDR blocks use a /16 VNet carved into three /24 subnets

### `main.tf`
- **Resource Group**: Logical container with environment and project tags
- **Virtual Network**: Isolated network, references RG via implicit dependency (`azurerm_resource_group.rg.name`)
- **3 Subnets**: Dedicated subnets for AKS, ML, and PostgreSQL workloads

### `outputs.tf`
- Exports resource IDs for downstream use (AKS cluster, ML workspace, PostgreSQL will reference these)

### `terraform.tfvars`
- Provides values for required variables (`resource_group_name`, `vnet_name`)

## Issues Encountered & Resolutions

### 1. Azure Region Policy Restriction

**Error:** `RequestDisallowedByAzure` - VNet creation blocked in `eastus` and `westus2`

**Cause:** Azure for Students subscription has a region policy restricting deployment to: `eastasia`, `southeastasia`, `centralindia`, `koreacentral`, `malaysiawest`

**Resolution:** Changed location to `southeastasia` in `variables.tf`

### 2. Provider Registration Timeout

**Error:** Timeout registering providers like `Microsoft.HDInsight`, `Microsoft.ContainerService`, etc.

**Cause:** Azure for Students subscription has limited provider access; Terraform tries to register all providers

**Resolution:** Skip provider registration with:
```powershell
$env:ARM_SKIP_PROVIDER_REGISTRATION = "true"
```

Also set in CI workflow as environment variable:
```yaml
env:
  ARM_SKIP_PROVIDER_REGISTRATION: true
```

### 3. Device Code Login

**Issue:** Browser-based `az login` fails in some environments

**Resolution:** Use device code flow:
```powershell
az login --use-device-code
```

## Commands Used

```bash
# Login
az login --use-device-code

# Set subscription
az account set --subscription "7d5c342f-6747-4ff7-b08c-e11900a922e8"

# Initialize
terraform init

# Plan
terraform plan

# Apply
terraform apply

# Destroy
terraform destroy

# Check allowed locations (debugging)
az account list-locations -o table
az policy assignment list -o json
```

## Skills Demonstrated

- Terraform HCL (resources, variables, outputs, providers)
- Azure networking (VNet, subnet CIDR design)
- IaC lifecycle management (init, plan, apply, destroy)
- Debugging Azure policy restrictions
- State management
