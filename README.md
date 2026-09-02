# Azure MLOps Pipeline 

End-to-end MLOps infrastructure on Azure, built with Terraform. 

## Current Progress

| Phase | Status | Details |
|-------|--------|---------|
| Terraform Networking | Done | VNet + 3 subnets (AKS, ML, PostgreSQL) |
| AKS Cluster | Upcoming | Kubernetes deployment |
| Azure ML Workspace | Upcoming | Model training pipeline |
| PostgreSQL | Upcoming | Metadata store |
| CI/CD Pipeline | Upcoming | GitHub Actions / Azure DevOps |

## Documentation

Detailed notes for each component are in [`docs/`](./docs/):

- [Terraform](./docs/terraform.md) - IaC setup, networking, issues resolved

## Quick Start

```bash
az login --use-device-code
terraform init && terraform apply
```

## Stack

Terraform | Azure | Kubernetes | Azure ML | PostgreSQL
