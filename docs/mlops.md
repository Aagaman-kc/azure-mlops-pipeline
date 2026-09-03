# MLOps Infrastructure - Azure Services

## Overview

Extended the Terraform configuration to provision four Azure services needed for an end-to-end MLOps pipeline: Azure ML Workspace, AKS, ACR, and PostgreSQL Flexible Server. All resources sit inside the networking foundation (VNet + subnets) created in the first phase.

## Architecture

```
Resource Group: rg-mlops-dev (Southeast Asia)
└── Virtual Network: vnet-mlops-dev (10.0.0.0/16)
    ├── aks-subnet (10.0.1.0/24)
    │   └── AKS Cluster (aks-dev)
    │       └── Default Node Pool: Standard_B2s_v2, 1 node
    │
    ├── ml-subnet (10.0.2.0/24)
    │   └── Azure ML Workspace (mlw-dev)
    │       ├── Key Vault (kv-dev-xxxxxx)
    │       ├── Storage Account (stmldevxxxxxx)
    │       └── Application Insights (appi-dev)
    │
    └── postgresql-subnet (10.0.3.0/24) [delegated]
        └── PostgreSQL Flexible Server (pg-dev-xxxxxx)
            ├── Private DNS Zone (privatelink.postgres.database.azure.com)
            └── VNet Link

Azure Container Registry (acrdevxxxxxx) - standalone, no subnet dependency
```

## Resource Summary

| Resource | Name Pattern | SKU/Tier | Purpose |
|----------|-------------|----------|---------|
| AKS Cluster | `aks-dev` | Standard_B2s_v2 | Deploy model inference API |
| ML Workspace | `mlw-dev` | - | Training, experiment tracking, model registry |
| Key Vault | `kv-dev-xxxxxx` | Standard | Store secrets for ML workspace |
| Storage Account | `stmldevxxxxxx` | Standard/LRS | ML artifacts, datasets, models |
| App Insights | `appi-dev` | Web | Monitor ML workspace activity |
| Container Registry | `acrdevxxxxxx` | Basic | Store Docker images for inference |
| PostgreSQL | `pg-dev-xxxxxx` | B_Standard_B1ms | Application/metadata database |
| Private DNS Zone | `privatelink.postgres.database.azure.com` | - | DNS resolution for PostgreSQL private endpoint |

---

## File-by-File Breakdown

### `provider.tf`

Added `data "azurerm_client_config" "current" {}` to dynamically fetch the current Azure tenant ID. This is needed by Key Vault — it requires `tenant_id` to know which Azure AD tenant it belongs to.

```hcl
data "azurerm_client_config" "current" {}
```

Without this, you'd have to hardcode the tenant ID, which is bad practice and breaks portability.

### `main.tf` — PostgreSQL Subnet Delegation

Added a `delegation` block to the PostgreSQL subnet:

```hcl
resource "azurerm_subnet" "postgresql" {
  name                = "postgresql-subnet"
  ...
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
```

**Why delegation?** Azure PostgreSQL Flexible Server requires a delegated subnet. This tells Azure: "this subnet is reserved exclusively for PostgreSQL Flexible Server." The `join/action` permission allows the PostgreSQL service to attach its network interface to this subnet.

Without delegation, `terraform apply` fails with:
```
Error: PostgreSQL Flexible Server requires a delegated subnet
```

### `machine_learning.tf`

Contains 4 resources that form the Azure ML ecosystem:

**1. `random_string.suffix`** — Generates a 6-character alphanumeric suffix (e.g., `a7k29x`). Used in resource names that must be globally unique (Key Vault, Storage Account). Terraform remembers this value in state, so it stays the same across applies unless the resource is destroyed and recreated.

**2. `azurerm_application_insights.appinsights`** — Monitoring service for the ML workspace. Collects telemetry, errors, and performance data. Uses `lifecycle { ignore_changes = [workspace_id] }` to prevent Terraform from fighting with Azure over the `workspace_id` attribute that Azure sets automatically after association.

**3. `azurerm_key_vault.kv`** — Secure storage for secrets and keys that Azure ML needs. References `data.azurerm_client_config.current.tenant_id` for tenant binding. `purge_protection_enabled = false` allows permanent deletion during development (otherwise soft-delete protection makes cleanup harder).

**4. `azurerm_storage_account.mlstorage`** — Stores ML artifacts: datasets, model files, training outputs, logs. Uses LRS (Locally Redundant Storage) for cost efficiency in dev.

**5. `azurerm_machine_learning_workspace.mlw`** — The central hub. Connects to all three supporting services via their IDs:
- `application_insights_id` → monitoring
- `key_vault_id` → secrets
- `storage_account_id` → artifacts

Uses `SystemAssigned` managed identity so the workspace can authenticate to other Azure resources without hardcoded credentials.

```
             ML Workspace
              /     |      \
             /      |       \
           🔐      📦       📊
       Key Vault  Storage  Insights
```

### `aks.tf`

Provisions the AKS cluster for model inference deployment:

```hcl
resource "azurerm_kubernetes_cluster" "aks" {
  name                = "aks-dev"
  dns_prefix          = "aksdev"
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
    network_policy = "calico"
    service_cidr   = "10.1.0.0/16"
    dns_service_ip = "10.1.0.10"
  }
}
```

Key decisions:

- **`Standard_B2s_v2`** — Smallest viable VM size for dev. Original default was too large/expensive.
- **`oidc_issuer_enabled = true`** — Enables OpenID Connect issuer for workload identity federation (needed later for AKS → ACR image pulls without secrets).
- **`network_plugin = "azure"`** — Uses Azure CNI for pod networking (pods get VNet IPs).
- **`network_policy = "calico"`** — Calico for network policy enforcement (pod-to-pod traffic control).
- **`service_cidr = "10.1.0.0/16"`** — Separate CIDR for Kubernetes services (doesn't overlap with VNet `10.0.0.0/16`).
- **`dns_service_ip = "10.1.0.10"`** — DNS server for cluster-internal service discovery.
- **`vnet_subnet_id`** — Places cluster nodes in the dedicated `aks-subnet`.

### `container_registry.tf`

```hcl
resource "azurerm_container_registry" "acr" {
  name                = "acrdevxxxxxx"
  sku                 = "Basic"
  admin_enabled       = false
}
```

- **SKU Basic** — Sufficient for dev. Supports image push/pull. Standard tier adds geo-replication and zone redundancy.
- **`admin_enabled = false`** — Intentionally disabling admin account. Will use managed identity + RBAC for AKS to pull images (more secure pattern).
- No subnet dependency — ACR is a PaaS service accessed via public endpoint (or via private endpoint in production).

### `postgresql.tf`

4 resources for private PostgreSQL access:

**1. `random_password.pg_password`** — Generates a 16-character password with special characters for the `psqladmin` admin user. Stored in Terraform state (for dev; production would use Key Vault).

**2. `azurerm_private_dns_zone.pg_dns`** — Creates the `privatelink.postgres.database.azure.com` DNS zone. Required for private endpoint DNS resolution.

**3. `azurerm_private_dns_zone_virtual_network_link.pg_dns_link`** — Links the private DNS zone to the VNet so that `pg-dev-xxxxxx.postgres.database.azure.com` resolves to the private IP inside the VNet.

**4. `azurerm_postgresql_flexible_server.pg`** — The database server:
- **SKU `B_Standard_B1ms`** — Burstable tier, eligible for free tier credits
- **Version 14** — PostgreSQL 14
- **Storage 32768 MB** (32 GB)
- **`delegated_subnet_id`** — Placed in the delegated `postgresql-subnet`
- **`private_dns_zone_id`** — Uses the private DNS zone for name resolution
- **`public_network_access_enabled = false`** — No public internet access (private only)
- **`lifecycle { ignore_changes = [zone] }`** — Prevents Terraform from trying to reset the availability zone Azure assigns

```
PostgreSQL Flexible Server
        │
        ├── delegated_subnet (10.0.3.0/24)
        ├── private_dns_zone
        │   └── VNet link
        └── no public access
```

### `outputs.tf`

Added `subnet_postgresql_id` output for downstream reference. Full outputs:

| Output | Value | Used By |
|--------|-------|---------|
| `resource_group_name` | rg name | Future resources |
| `vnet_id` | VNet ID | DNS zone linking |
| `subnet_aks_id` | AKS subnet ID | AKS node pool |
| `subnet_ml_id` | ML subnet ID | Future ML compute |
| `subnet_postgresql_id` | PG subnet ID | PostgreSQL server |

---

## Issues Encountered & Resolutions

### 1. AKS VM Size Error

**Error:** The specified VM size `Standard_B2s` is not available in the `southeastasia` region.

**Resolution:** Changed to `Standard_B2s_v2` which is available in the target region. Always verify VM size availability with:
```powershell
az vm list-sizes --location southeastasia --query "[?contains(name, 'Standard_B2s')]" -o table
```

### 2. PostgreSQL Public Network Access

**Error:** Terraform plan wanted to set `public_network_access_enabled = true` by default.

**Resolution:** Explicitly set `public_network_access_enabled = false` in the PostgreSQL resource. Combined with the delegated subnet and private DNS zone, this ensures the database is only accessible from within the VNet.

### 3. Application Insights workspace_id Conflict

**Error:** Azure auto-assigns a `workspace_id` to Application Insights after creation, but Terraform doesn't know about it on the next plan → perpetual diff.

**Resolution:** Added `lifecycle { ignore_changes = [workspace_id] }` to the Application Insights resource. This tells Terraform to ignore that attribute during diff calculations.

### 4. PostgreSQL zone Drift

**Error:** Azure assigns an availability zone to the server, but Terraform doesn't track it → plan shows a change every time.

**Resolution:** Added `lifecycle { ignore_changes = [zone] }` to the PostgreSQL resource.

### 5. AKS Network Profile Missing

**Error:** Without explicit `network_profile`, AKS defaults caused issues with pod networking.

**Resolution:** Added explicit `network_profile` block with `azure` plugin, `calico` policy, `service_cidr`, and `dns_service_ip`. The service CIDR `10.1.0.0/16` was chosen to avoid overlapping with the VNet `10.0.0.0/16`.

### 6. AKS OIDC Issuer

**Issue:** Needed workload identity federation for secure AKS → ACR integration without image pull secrets.

**Resolution:** Enabled `oidc_issuer_enabled = true` on the AKS cluster.

### 7. Provider Registration Timeout

**Error:** `az provider register --namespace Microsoft.ContainerService` timed out.

**Cause:** Azure for Students subscription has limited provider access.

**Resolution:**
```powershell
$env:ARM_SKIP_PROVIDER_REGISTRATION = "true"
```

---

## Commands Used

```powershell
# Login
az login --use-device-code
az account set --subscription "7d5c342f-6747-4ff7-b08c-e11900a922e8"

# Provider registration
az provider list --query "[?registrationState=='Registered']" -o table
az provider register --namespace Microsoft.ContainerService
az provider register --namespace Microsoft.MachineLearningServices
az provider register --namespace Microsoft.ContainerRegistry
az provider register --namespace Microsoft.DBforPostgreSQL

# Skip provider registration if timeouts occur
$env:ARM_SKIP_PROVIDER_REGISTRATION = "true"

# Terraform workflow
terraform init
terraform plan
terraform apply
terraform destroy

# Verify VM size availability
az vm list-sizes --location southeastasia -o table

# Check registered providers
az provider list --query "[?registrationState=='Registered']" -o table
```

---

## Network Architecture Summary

```
VNet: 10.0.0.0/16
│
├── 10.0.1.0/24  aks-subnet          → AKS nodes (Standard_B2s_v2)
├── 10.0.2.0/24  ml-subnet           → Azure ML compute (future use)
├── 10.0.3.0/24  postgresql-subnet   → PostgreSQL Flexible Server (delegated)
│
└── Kubernetes internal: 10.1.0.0/16 (service_cidr, separate from VNet)
    └── DNS: 10.1.0.10
```

**Key design decisions:**
- `/16` VNet gives 65,536 IPs total
- Three `/24` subnets give 256 IPs each (sufficient for dev)
- PostgreSQL subnet is delegated — only PostgreSQL Flexible Server can use it
- Kubernetes service CIDR is `10.1.0.0/16` to avoid collision with VNet `10.0.0.0/16`

---

## Skills Demonstrated

- **Terraform HCL** — Resources, data sources, variables, outputs, lifecycle rules, random providers
- **Azure ML ecosystem** — Workspace, Key Vault, Storage, Application Insights integration
- **AKS provisioning** — Node pools, managed identity, OIDC issuer, network profiles (Azure CNI + Calico)
- **Azure Container Registry** — PaaS registry with managed identity auth (no admin account)
- **PostgreSQL Flexible Server** — Private access with delegated subnet, private DNS zone, VNet linking
- **Network security** — Delegated subnets, private endpoints, no public access on database
- **IaC lifecycle** — Managing Azure provider registration, state drift with lifecycle ignore_changes
- **Debugging** — VM size availability, provider timeouts, attribute drift (workspace_id, zone)

---

## Next Steps

1. **AKS → ACR integration** — Configure AKS to pull images from ACR using managed identity
2. **Azure ML Compute** — Create compute cluster in `ml-subnet` for training jobs
3. **CI/CD pipeline** — GitHub Actions to build Docker image, push to ACR, deploy to AKS
4. **PostgreSQL database creation** — Connect and create application database
5. **Monitoring** — Wire Application Insights + AKS logs to a dashboard
