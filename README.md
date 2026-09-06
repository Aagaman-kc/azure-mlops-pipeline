# Azure MLOps Pipeline 

End-to-end MLOps infrastructure on Azure, built with Terraform. 

## Current Progress

| Phase | Status | Details |
|-------|--------|---------|
| Terraform Networking | Done | VNet + 3 subnets (AKS, ML, PostgreSQL) |
| AKS Cluster | Done | Standard_B2s_v2, Azure CNI + Calico, OIDC enabled |
| Azure ML Workspace | Done | ML workspace + Key Vault + Storage + App Insights |
| ACR | Done | Basic tier, managed identity auth |
| PostgreSQL | Done | Flexible Server, private access, delegated subnet |
| CI/CD Pipeline | Done | GitHub Actions + Azure OIDC, Terraform validate on push/PR |
| Monitoring & Logging | Upcoming | Application Insights dashboards |

## Documentation

Detailed notes for each component are in [`docs/`](./docs/):

- [Terraform](./docs/terraform.md) - IaC setup, networking, issues resolved
- [MLOps Infrastructure](./docs/mlops.md) - AKS, Azure ML, ACR, PostgreSQL setup and issues
- [CI/CD Pipeline](./docs/cicd.md) - GitHub Actions + Azure OIDC, federated credentials, workflow setup

## Quick Start

```bash
az login --use-device-code
terraform init && terraform apply
```

## Stack

Terraform | Azure | Kubernetes | Azure ML | PostgreSQL
