# Azure MLOps Pipeline 

End-to-end MLOps infrastructure on Azure, built with Terraform. 

## Current Progress

| Phase | Status | Details |
|-------|--------|---------|
| Terraform Networking | Done | VNet + 3 subnets (AKS, ML, PostgreSQL) |
| AKS Cluster | Done | Standard_B2s_v2, Azure CNI + Calico, OIDC enabled |
| Azure ML Workspace | Done | ML workspace (v2) v4 + Key Vault + Storage + App Insights |
| ACR | Done | Basic tier, managed identity auth |
| PostgreSQL | Done | Flexible Server, private access, delegated subnet |
| CI/CD Pipeline | Done | GitHub Actions + Azure OIDC, Terraform validate on push/PR |
| Local MLflow | Done | Iris classification, local experiment tracking |
| MLflow Model Registry | Done | Local + Azure ML, model registration, versioning, stage promotion |
| Automated Training | Done | GitHub Actions + OIDC, pinned deps, MLflow remote tracking |
| Monitoring & Logging | Upcoming | Application Insights dashboards |
| Cloud ML Compute | Upcoming | Pending quota increase for Azure ML compute |

## Documentation

Detailed notes for each component are in [`docs/`](./docs/):

- [Terraform](./docs/terraform.md) - IaC setup, networking, issues resolved
- [MLOps Infrastructure](./docs/mlops.md) - AKS, Azure ML, ACR, PostgreSQL setup, MLflow training, cost management
- [CI/CD Pipeline](./docs/cicd.md) - GitHub Actions + Azure OIDC, federated credentials, workflow fixes, timeout & provider registration issues
- [ML Training & Model Registry](./docs/ml-training.md) - MLflow local + Azure ML tracking, model registration, versioning, GitHub Actions automated training, 11 errors resolved

## Problems We Hit → What They Taught Us

| Error | Root cause | Lesson |
|-------|-----------|--------|
| Region 403 forbidden | Azure policy restricts student subs to specific regions | Always check `az policy assignment list` when resources fail mysteriously |
| AKS VM size not allowed | Not all VM SKUs exist in all regions | Check `az vm list-skus --location X` |
| Service CIDR overlap | Kubernetes default service CIDR collided with VNet | K8s needs its own non-overlapping CIDR |
| Soft-deleted ML workspace | Azure soft-deletes workspaces for 14 days | Purge or rename |
| ML compute quota = 0 vCPU | Student subs have restricted ML compute quota | Verify quota before designing compute-heavy resources |
| OIDC subject mismatch | GitHub's subject includes numeric org/repo IDs | Copy the exact subject from the error log |
| Provider signature expired | Terraform 1.6.0 shipped with an old GPG key | Upgrade Terraform |
| Workflow hung 6 hours | Terraform tried to auto-register 60+ resource providers | Set `ARM_SKIP_PROVIDER_REGISTRATION=true` |
| State lock error | A previous Terraform process didn't exit cleanly | Delete `.terraform.tfstate.lock.info` |
| Costs appeared ($1.07) | VNet public IP, storage, AKS node still running | Always `terraform destroy` or `az group delete` after sessions |

Every one of these is a genuine real-world MLOps problem. Your ability to debug them is the actual skill employers want.

## Quick Start

```bash
az login --use-device-code
terraform init && terraform apply
```

## Stack

Terraform | Azure | Kubernetes | Azure ML | PostgreSQL | MLflow | GitHub Actions
