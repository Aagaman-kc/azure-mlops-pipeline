# Terraform - Azure MLOps Networking

Provisions the networking foundation (VNet + subnets) for the MLOps pipeline.

## Architecture

```
rg-mlops-dev → vnet-mlops-dev (10.0.0.0/16)
├── aks-subnet         10.0.1.0/24
├── ml-subnet          10.0.2.0/24
└── postgresql-subnet  10.0.3.0/24
```

## Quick Start

```bash
$env:ARM_SKIP_PROVIDER_REGISTRATION = "true"
terraform init
terraform plan
terraform apply
```

## Detailed Documentation

See [`../docs/terraform.md`](../docs/terraform.md) for file breakdown, issues resolved, and commands used.
