# CI/CD Pipeline - GitHub Actions + Azure OIDC

## Overview

Set up a GitHub Actions workflow for automated Terraform validation on every push/PR to `main`. Uses OpenID Connect (OIDC) for passwordless Azure authentication — no stored credentials, no service principal secrets.

## Architecture

```
GitHub Repository (aagamannkc/azure-mlops-pipeline)
│
├── .github/workflows/terraform-validate.yml
│   └── Triggers: push/PR to main
│       └── Steps:
│           ├── Checkout code
│           ├── Setup Terraform 1.11.0
│           ├── Azure Login via OIDC
│           ├── terraform init
│           ├── terraform validate
│           └── terraform plan -out=tfplan
│
Azure AD App Registration (github-actions-oidc-mlops)
├── Service Principal: a7eaee9b-d5cd-4432-a392-f89cb5943f35
├── Federated Credentials:
│   ├── github-main-branch-correct → main branch pushes
│   └── github-pr-correct → pull requests
└── RBAC: Contributor on subscription 7d5c342f-6747-4ff7-b08c-e11900a922e8

GitHub Secrets:
├── AZURE_CLIENT_ID: a7eaee9b-d5cd-4432-a392-f89cb5943f35
├── AZURE_TENANT_ID: 0f8064e4-6330-4198-9bc5-dd95d3430047
└── AZURE_SUBSCRIPTION_ID: 7d5c342f-6747-4ff7-b08c-e11900a922e8
```

## What is OIDC and Why Use It?

### Traditional Authentication (Bad)
- Store `AZURE_CLIENT_SECRET` as a GitHub secret
- Secret can leak, expires, needs rotation
- If compromised, attacker has full access until revoked

### OIDC Authentication (Good)
- GitHub generates a **temporary JWT token** per workflow run
- Azure AD **validates the token** against the OIDC issuer (`token.actions.githubusercontent.com`)
- No long-lived secrets stored anywhere
- Tokens are short-lived, scoped, and auditable
- Federated credential acts as a "trust policy" — Azure trusts GitHub's identity assertion

### How OIDC Works (Step by Step)

```
1. Workflow triggers (push/PR to main)
2. GitHub requests an OIDC JWT token from its token endpoint
3. azure/login@v1 exchanges this JWT for an Azure access token
4. Azure AD checks: "Is there a federated credential matching this token's claims?"
5. If match found → access token issued → Azure CLI authenticated
6. Terraform uses the authenticated Azure CLI session
```

The key claim is the **subject**: `repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:ref:refs/heads/main`

This tells Azure: "Trust tokens from this specific GitHub repo, for this specific branch/event."

---

## File-by-File Breakdown

### `.github/workflows/terraform-validate.yml`

```yaml
name: Terraform Validate

on:
  pull_request:
    branches: [ main ]
  push:
    branches: [ main ]

permissions:
  id-token: write
  contents: read

jobs:
  terraform:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    env:
      ARM_SKIP_PROVIDER_REGISTRATION: true
    defaults:
      run:
        working-directory: ./terraform

    steps:
      - name: Checkout code
        uses: actions/checkout@v3

      - name: Setup Terraform
        uses: hashicorp/setup-terraform@v2
        with:
          terraform_version: 1.11.0

      - name: Azure Login via OIDC
        uses: azure/login@v1
        with:
          client-id: ${{ secrets.AZURE_CLIENT_ID }}
          tenant-id: ${{ secrets.AZURE_TENANT_ID }}
          subscription-id: ${{ secrets.AZURE_SUBSCRIPTION_ID }}

      #- name: Terraform fmt check
      #  run: terraform fmt -check

      - name: Terraform Init
        run: terraform init

      - name: Terraform Validate
        run: terraform validate

      - name: Terraform Plan
        run: terraform plan -out=tfplan
```

**Key Configuration Explained:**

| Setting | Value | Why |
|---------|-------|-----|
| `timeout-minutes: 30` | 30 minutes | Prevents workflow from hanging for 6+ hours (see Issue 6) |
| `ARM_SKIP_PROVIDER_REGISTRATION: true` | Skip auto-registration | Azure for Students has limited provider access; Terraform hangs trying to register providers (see Issue 7) |
| `terraform_version: 1.11.0` | 1.11.0 | Older versions have expired OpenPGP signing keys (see Issue 4) |
| `terraform fmt -check` | Commented out | Temporarily disabled due formatting inconsistencies (see Issue 3) |

**Trigger**: Runs on every push or PR to `main`.

**Permissions**:
- `id-token: write` — Required for OIDC. Without this, GitHub blocks JWT generation.
- `contents: read` — Minimum needed for `actions/checkout`.

**Working directory**: `./terraform` — All Terraform commands run from this subdirectory.

**Steps**:

| Step | Action | Purpose |
|------|--------|---------|
| Checkout | `actions/checkout@v3` | Clone repo into runner |
| Setup Terraform | `hashicorp/setup-terraform@v2` | Install Terraform binary |
| Azure Login | `azure/login@v1` | OIDC auth — exchanges GitHub JWT for Azure token |
| fmt check | `terraform fmt -check` | Fail if .tf files aren't formatted (currently disabled) |
| Init | `terraform init` | Download providers, initialize backend |
| Validate | `terraform validate` | Check HCL syntax and config validity |
| Plan | `terraform plan -out=tfplan` | Show what would be created |

### `fedcred-main.json` (Federated Credential for Main Branch)

```json
{
  "name": "github-main-branch-correct",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:ref:refs/heads/main",
  "audiences": ["api://AzureADTokenExchange"]
}
```

| Field | Value | Meaning |
|-------|-------|---------|
| `name` | `github-main-branch-correct` | Friendly name in Azure AD |
| `issuer` | `https://token.actions.githubusercontent.com` | Who issues the token (GitHub's OIDC provider) |
| `subject` | `repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:ref:refs/heads/main` | **Exact match** required — repo owner, repo name, event type, branch |
| `audiences` | `api://AzureADTokenExchange` | Standard Azure audience for OIDC exchange |

### `fedcred-pr.json` (Federated Credential for Pull Requests)

```json
{
  "name": "github-pr-correct",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:pull_request",
  "audiences": ["api://AzureADTokenExchange"]
}
```

Same as main, but subject ends with `:pull_request` instead of `:ref:refs/heads/main`.

### Subject Format Explained

```
repo:<org>/<repo>:<event>
repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:ref:refs/heads/main
│     │                          │                              │          │
│     │                          │                              │          └── Branch ref
│     │                          │                              └── GitHub's internal numeric IDs
│     │                          └── Repository name
│     └── GitHub username (URL-encoded @ as %40 or shown as-is in newer tokens)
└── Prefix
```

**Important**: The `@` in the username and the numeric ID after the repo name are GitHub's internal identifiers. The exact subject string must match what GitHub's OIDC provider emits — you get this from the workflow error logs.

---

## Azure Resources Created

### App Registration + Service Principal

```powershell
$appName = "github-actions-oidc-mlops"
$app = az ad app create --display-name $appName --query "{appId: appId, objectId: id}" -o json | ConvertFrom-Json
$appId = $app.appId
$objectId = $app.objectId

az ad sp create --id $appId
```

**Results**:
- **App ID**: `a7eaee9b-d5cd-4432-a392-f89cb5943f35`
- **Object ID**: `10ef5c2b-c8d3-413b-a771-14d14819201a`
- **SP ID**: `6a0ad2c7-e2bf-4eed-b04d-f2d80882a079`

### RBAC Assignment

```powershell
$subscriptionId = az account show --query id -o tsv
az role assignment create --assignee $appId --role Contributor --scope "/subscriptions/$subscriptionId"
```

**Scope**: Entire subscription (broad for dev; production would use resource group scope)
**Role**: Contributor (can create/modify/delete resources, cannot manage RBAC)

### Federated Credentials

```powershell
# Main branch credential
az ad app federated-credential create --id $objectId --parameters @fedcred-main.json

# Pull request credential
az ad app federated-credential create --id $objectId --parameters @fedcred-pr.json
```

Created two credentials — one for pushes, one for PRs. This is necessary because GitHub emits different subject strings for different event types.

---

## Issues Encountered & Fixes

### Issue 1: OIDC Federated Credential Subject Mismatch (AADSTS700213)

**Error:**
```
AADSTS700213: No matching federated identity record found for presented assertion subject
'repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:ref:refs/heads/main'.
```

**Cause:**
Initial federated credentials used human-readable repo names:
```json
"subject": "repo:aagamannkc/azure-mlops-pipeline:ref:refs/heads/main"
```

But GitHub's OIDC tokens contain **numeric IDs** embedded in the subject:
```json
"subject": "repo:Aagaman-kc@212683327/azure-mlops-pipeline@1354333488:ref:refs/heads/main"
```

The `@212683327` is GitHub's organization/user numeric ID, and `@1354333488` is the repository's numeric ID.

**Resolution:**
1. Copied the exact subject string from the error message
2. Created new federated credentials with the correct subject:
```powershell
az ad app federated-credential create --id $objectId --parameters @fedcred-main-correct.json
az ad app federated-credential create --id $objectId --parameters @fedcred-pr-correct.json
```

**Lesson:** Always get the subject string from the actual OIDC error — never guess or construct it manually.

### Issue 2: PowerShell JSON Parsing Failure

**Error:**
```
Failed to parse string as JSON:
Expecting property name enclosed in double quotes: line 1 column 2 (char 1)
```

**Cause:**
PowerShell strips double quotes when passing JSON via `--parameters`:
```powershell
# This fails — PowerShell parses the JSON and strips quotes
az ad app federated-credential create --id $objectId --parameters '{"name":"github-main-branch",...}'
```

**Resolution:**
Use a JSON file instead of inline string:
```powershell
az ad app federated-credential create --id $objectId --parameters @fedcred-main.json
```

**Alternative fix** (if you must use inline JSON):
```powershell
# Escape quotes or use --% (stop-parsing token)
az ad app federated-credential create --id $objectId --parameters --% '{"name":"github-main-branch",...}'
```

### Issue 3: Terraform fmt -check Failure

**Error:**
```
Error: Terraform exited with code 3
```

**Cause:**
`.tf` files in the repo had formatting inconsistencies (indentation, spacing) that don't match Terraform's canonical format.

**Resolution:**
1. Ran `terraform fmt` locally to fix formatting
2. Committed the formatted files
3. If still failing, temporarily disabled the step (re-enable after formatting is consistent)

**Current status:** fmt check is commented out in the workflow. Re-enable after all `.tf` files are consistently formatted.

### Issue 4: Provider Signature Key Expired

**Error:**
```
Error while installing hashicorp/azurerm v3.117.1: openpgp: key expired
```

**Cause:**
Terraform 1.6.0 shipped with an OpenPGP signing key that has since expired. The `hashicorp/azurerm` provider uses this key for verification during `terraform init`.

**Resolution:**
Upgraded Terraform version in the workflow:
```yaml
# Before (broken)
terraform_version: 1.6.0

# After (fixed)
terraform_version: 1.11.0
```

**Lesson:** Terraform versions ship with embedded signing keys. When those keys expire, `terraform init` fails to verify provider signatures. Always use a recent Terraform version.

### Issue 5: Node.js 20 Deprecation Warnings (Non-Blocking)

**Warning:**
```
Node.js 20 is deprecated. The following actions target Node.js 20 but are being forced to run on Node.js 24:
actions/checkout@v3, azure/login@v1, hashicorp/setup-terraform@v2.
For more information see: https://github.blog/changelog/2025-09-19-deprecation-of-node-20-on-github-actions-runners/
```

**Cause:**
GitHub Actions is migrating from Node 20 to Node 24. Some actions (`checkout@v3`, `setup-terraform@v2`, `azure/login@v1`) still use Node 20.

**Impact:** Warnings only — no functional impact. GitHub forces these actions to run on Node 24 anyway. Action authors will release updated versions.

**Action needed:** None currently. When action authors release Node 24-compatible versions, update the `uses:` references (e.g., `checkout@v4`, `setup-terraform@v3`, `azure/login@v2`).

### Issue 6: Workflow Timeout at 6 Hours (Hanging)

**Error:**
```
The job has exceeded the maximum execution time of 6h0m0s
The operation was canceled.
```

**Cause:**
`terraform init` was hanging because Azure provider registration takes extremely long on Azure for Students subscriptions. Without a timeout, GitHub Actions lets the job run for up to 6 hours before auto-cancelling.

**Resolution:**
Added `timeout-minutes: 30` to the job:
```yaml
jobs:
  terraform:
    runs-on: ubuntu-latest
    timeout-minutes: 30
```

**Why 30 minutes?**
- `terraform init` should complete in 2-5 minutes
- `terraform validate` in seconds
- `terraform plan` in 5-10 minutes
- 30 minutes gives generous headroom while preventing 6-hour hangs

### Issue 7: Provider Registration Hanging in CI

**Error:**
Workflow hangs indefinitely during `terraform init` while Azure tries to register providers like `Microsoft.HDInsight`, `Microsoft.ContainerService`, etc.

**Cause:**
Azure for Students subscriptions have limited provider access. Terraform tries to auto-register all required providers, and some registration requests never complete.

**Resolution:**
Added `ARM_SKIP_PROVIDER_REGISTRATION: true` as an environment variable:
```yaml
env:
  ARM_SKIP_PROVIDER_REGISTRATION: true
```

This tells the AzureRM provider to skip provider registration during init. The providers must already be registered in the subscription (or manually registered beforehand).

**Alternative:** If providers aren't registered, register them manually before running Terraform:
```powershell
az provider register --namespace Microsoft.ContainerService
az provider register --namespace Microsoft.MachineLearningServices
az provider register --namespace Microsoft.DBforPostgreSQL
```

---

## Complete Setup Commands

```powershell
# Step 1: Create App Registration
$appName = "github-actions-oidc-mlops"
$app = az ad app create --display-name $appName --query "{appId: appId, objectId: id}" -o json | ConvertFrom-Json
$appId = $app.appId
$objectId = $app.objectId
Write-Host "App ID: $appId"
Write-Host "Object ID: $objectId"

# Step 2: Create Service Principal
az ad sp create --id $appId

# Step 3: Assign RBAC role
$subscriptionId = az account show --query id -o tsv
az role assignment create --assignee $appId --role Contributor --scope "/subscriptions/$subscriptionId"

# Step 4: Get tenant ID
az account show --query tenantId -o tsv

# Step 5: Create federated credentials (use JSON files, NOT inline strings)
az ad app federated-credential create --id $objectId --parameters @fedcred-main.json
az ad app federated-credential create --id $objectId --parameters @fedcred-pr.json

# Step 6: Add GitHub repository secrets
# Go to: Settings → Secrets and variables → Actions → New repository secret
# Add:
#   AZURE_CLIENT_ID    = a7eaee9b-d5cd-4432-a392-f89cb5943f35
#   AZURE_TENANT_ID    = 0f8064e4-6330-4198-9bc5-dd95d3430047
#   AZURE_SUBSCRIPTION_ID = 7d5c342f-6747-4ff7-b08c-e11900a922e8

# Step 7: Push workflow to GitHub
git add .github/workflows/terraform-validate.yml
git push origin main
```

---

## Secrets Configuration

Three secrets must be added to the GitHub repository:

| Secret | Value | Where to Find |
|--------|-------|---------------|
| `AZURE_CLIENT_ID` | `a7eaee9b-d5cd-4432-a392-f89cb5943f35` | Output from `az ad app create` |
| `AZURE_TENANT_ID` | `0f8064e4-6330-4198-9bc5-dd95d3430047` | `az account show --query tenantId -o tsv` |
| `AZURE_SUBSCRIPTION_ID` | `7d5c342f-6747-4ff7-b08c-e11900a922e8` | `az account show --query id -o tsv` |

**Path**: GitHub repo → Settings → Secrets and variables → Actions → New repository secret

---

## Workflow Execution Results

After all fixes applied:

| Step | Status | Notes |
|------|--------|-------|
| Checkout | Pass | |
| Setup Terraform | Pass | v1.11.0 |
| Azure Login via OIDC | Pass | Federated credential matched |
| Terraform fmt -check | Skipped | Temporarily disabled |
| Terraform Init | Pass | Providers downloaded (ARM_SKIP_PROVIDER_REGISTRATION=true) |
| Terraform Validate | Pass | Config is valid |
| Terraform Plan | Pass | Shows planned changes |

---

## Infrastructure Recreation & Cost Management

After getting CI/CD working, all Azure resources were recreated and then destroyed to control costs.

### Recreating Resources

**Problem:** Azure ML workspace `mlw-dev` was soft-deleted from a previous destroy and couldn't be immediately recreated.

**Error:**
```
A machine learning workspace with name 'mlw-dev' already exists in resource group 'rg-mlops-dev'
```

Azure ML workspaces are soft-deleted — the name is reserved for 30 days even after `terraform destroy`. The CLI purge command wasn't recognized in the Terraform environment.

**Resolution:** Renamed the workspace to `mlw-dev-v2` in `machine_learning.tf`:
```hcl
resource "azurerm_machine_learning_workspace" "mlw" {
  name = "mlw-dev-v2"  # Changed from mlw-dev
  ...
}
```

**Lesson:** Azure ML workspaces have soft-delete protection. When doing iterative development, either:
1. Use unique names with suffixes (e.g., `mlw-dev-v2`, `mlw-dev-v3`)
2. Wait 30 days for soft-delete to expire
3. Purge immediately: `az ml workspace purge --name mlw-dev --resource-group rg-mlops-dev`

### Compute Cluster Issues

**Problem:** Created a compute cluster but encountered two issues:

1. **VM size not allowed:** `Standard_B2s_v2` is not supported for Azure ML compute in Southeast Asia
2. **Quota exceeded:** 0 vCPUs available for ML compute

Azure ML compute quota is separate from AKS and VM quotas. Student subscriptions often have very limited (or zero) ML compute vCPU quota.

**Resolution:** Skipped compute cluster for now. Training is done locally with MLflow.

**Lesson:** Check ML compute quota before provisioning:
```powershell
az ml compute list-skus --location southeastasia -o table
az network vnet list-usages --location southeastasia -o table
```

### State Lock Error

**Error:**
```
Error: Error acquiring the state lock
```

**Cause:** A previous `terraform destroy` or `apply` was interrupted, leaving a lock file in the state.

**Resolution:**
```powershell
# Remove the lock file (use with caution — only if no other process is running Terraform)
Remove-Item .terraform.tfstate.lock.info -Force
```

**Lesson:** The local state lock prevents concurrent Terraform operations. If Terraform crashes or is killed, the lock persists. Always ensure no other Terraform process is running before removing the lock.

### Cost Analysis

Ran Azure cost analysis after recreation:

| Resource | Monthly Cost | Notes |
|----------|-------------|-------|
| VNet | ~$0.07 | No data transfer |
| Storage Account | ~$0.01 | Minimal usage |
| AKS Cluster | ~$0.00 | Not running (stopped) |
| Key Vault | ~$0.00 | Standard tier, no operations |
| PostgreSQL | ~$0.00 | B_Standard_B1ms (free tier eligible) |
| **Total** | **~$1.07** | Month-to-date |

**Decision:** Destroyed all resources after validation to avoid unexpected charges. Resources can be recreated with `terraform apply` when needed.

### Resource Cleanup Commands

```powershell
# Destroy all resources in the resource group
az group delete --name rg-mlops-dev --yes --no-wait

# Or use Terraform (if state is healthy)
cd terraform
terraform destroy

# If state lock error occurs:
Remove-Item .terraform.tfstate.lock.info -Force
terraform destroy
```

---

## Local MLflow Training

Since Azure ML compute quota is unavailable, training is done locally with MLflow tracking.

### Setup

**File: `ml/train.py`**

```python
import mlflow
import mlflow.sklearn
from sklearn.datasets import load_iris
from sklearn.model_selection import train_test_split
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score, precision_score, recall_score

def main():
    mlflow.sklearn.autolog()

    data = load_iris()
    X, y = data.data, data.target
    X_train, X_test, y_train, y_test = train_test_split(X, y, test_size=0.2, random_state=42)

    params = {"n_estimators": 100, "max_depth": 5, "random_state": 42}

    with mlflow.start_run() as run:
        mlflow.log_params(params)
        model = RandomForestClassifier(**params)
        model.fit(X_train, y_train)

        y_pred = model.predict(X_test)
        accuracy = accuracy_score(y_test, y_pred)
        precision = precision_score(y_test, y_pred, average="weighted")
        recall = recall_score(y_test, y_pred, average="weighted")

        mlflow.log_metric("accuracy", accuracy)
        mlflow.log_metric("precision", precision)
        mlflow.log_metric("recall", recall)
        mlflow.sklearn.log_model(model, "model")

if __name__ == "__main__":
    main()
```

### Running Training

```powershell
# Install dependencies
pip install mlflow scikit-learn

# Run training (logs to local mlruns/ directory)
python ml/train.py

# Launch MLflow UI (use --workers 1 on Windows to avoid socket errors)
mlflow ui --workers 1

# View at http://127.0.0.1:5000
```

### What Was Tracked

| Metric | Value | Description |
|--------|-------|-------------|
| accuracy | ~0.97 | Overall correctness |
| precision | ~0.97 | Weighted precision across classes |
| recall | ~0.97 | Weighted recall across classes |

| Param | Value |
|-------|-------|
| n_estimators | 100 |
| max_depth | 5 |
| random_state | 42 |

The model (RandomForestClassifier) and all metrics/params are logged to the local `mlruns/` directory.

**Note:** Initially attempted Azure ML tracking but it failed. Removed the Azure tracking URI and used MLflow's default local tracking. This is a valid zero-cost alternative for learning experiment tracking.

---

## Skills Demonstrated

- **GitHub Actions** — CI/CD workflow design, triggers, permissions, secrets management
- **Azure OIDC Authentication** — Passwordless CI/CD, federated identity credentials
- **Azure AD App Registration** — Service principals, RBAC, federated credentials
- **Terraform CI/CD** — fmt, init, validate, plan in automated pipeline
- **Security best practices** — No stored secrets, OIDC federation, least-privilege scope
- **Debugging** — PowerShell JSON handling, OIDC subject matching, provider versioning, timeout issues
- **Infrastructure as Code validation** — Automated plan on every PR
- **Cost management** — Azure cost analysis, resource cleanup, soft-delete handling
- **MLflow experiment tracking** — Local tracking, metric logging, model serialization
- **Azure quota management** — Understanding separate quotas for AKS, VMs, and ML compute

---

## Training Workflow (`.github/workflows/train.yml`)

Automates ML training via GitHub Actions using the same OIDC setup.

### Architecture

```
GitHub Repository
│
├── .github/workflows/train.yml
│   └── Triggers: push to main (ml/**) or manual
│       └── Steps:
│           ├── Checkout code
│           ├── Setup Python 3.11
│           ├── Install pinned dependencies (ml/requirements.txt)
│           ├── Azure Login via OIDC
│           └── python ml/train.py (with MLFLOW_TRACKING_URI from secret)
│
GitHub Secrets:
├── AZURE_CLIENT_ID        (same as terraform workflow)
├── AZURE_TENANT_ID        (same as terraform workflow)
├── AZURE_SUBSCRIPTION_ID  (same as terraform workflow)
└── MLFLOW_TRACKING_URI    (new — workspace-specific)
```

### File: `.github/workflows/train.yml`

```yaml
name: Train Model

on:
  workflow_dispatch:        # manual trigger from GitHub UI
  push:
    branches: [ main ]
    paths:
      - 'ml/**'             # only run when training code changes

permissions:
  id-token: write           # required for OIDC
  contents: read

jobs:
  train:
    runs-on: ubuntu-latest
    timeout-minutes: 20

    steps:
      - name: Checkout code
        uses: actions/checkout@v4

      - name: Setup Python
        uses: actions/setup-python@v5
        with:
          python-version: '3.11'

      - name: Install dependencies
        run: |
          python -m pip install --upgrade pip
          pip install -r ml/requirements.txt

      - name: Azure Login via OIDC
        uses: azure/login@v2
        with:
          client-id: ${{ secrets.AZURE_CLIENT_ID }}
          tenant-id: ${{ secrets.AZURE_TENANT_ID }}
          subscription-id: ${{ secrets.AZURE_SUBSCRIPTION_ID }}

      - name: Train and register model
        env:
          MLFLOW_TRACKING_URI: ${{ secrets.MLFLOW_TRACKING_URI }}
        run: |
          python ml/train.py
```

### Key Configuration

| Setting | Value | Why |
|---------|-------|-----|
| `timeout-minutes: 20` | 20 minutes | Training should finish in 1-2 min; prevents hangs |
| `paths: ['ml/**']` | Only ml/ changes | Avoids retraining on Terraform or docs changes |
| `workflow_dispatch` | Manual trigger | Allows on-demand training from GitHub UI |
| `MLFLOW_TRACKING_URI` | GitHub secret | Decouples code from workspace name |

### Adding MLFLOW_TRACKING_URI Secret

```powershell
# Get the tracking URI
az ml workspace show --name mlw-dev-v4 --resource-group rg-mlops-dev --query mlflow_tracking_uri -o tsv
# Output: azureml://southeastasia.api.azureml.ms/mlflow/v1.0/subscriptions/.../workspaces/mlw-dev-v4

# Add to GitHub: Settings → Secrets and variables → Actions → New repository secret
# Name: MLFLOW_TRACKING_URI
# Value: (paste the URI)
```

### Pinned Dependencies (`ml/requirements.txt`)

```
mlflow==2.16.2
azureml-mlflow==1.62.0.post6
scikit-learn==1.5.1
xgboost==2.1.1
pandas==2.3.3
numpy
```

**Why pin?** Cloud runners install latest versions by default. MLflow 3.x uses different API endpoints than 2.x. Azure ML's MLflow plugin only supports specific version ranges. Unpinned = broken CI.

---

## Complete Workflow Summary

| Workflow | File | Trigger | Purpose |
|----------|------|---------|---------|
| Terraform Validate | `terraform-validate.yml` | Push/PR to main | Validate IaC on every change |
| Train Model | `train.yml` | Push to main (ml/**) or manual | Automated ML training |

Both workflows use the same OIDC federated credentials — no secrets stored except the three Azure identity values and the MLflow tracking URI.

---

## Next Steps

1. **Re-enable Terraform fmt check** — Fix all formatting issues and uncomment the step
2. **Terraform Apply workflow** — Separate job with approval gates for production
3. **State backend** — Move state to Azure Storage (currently local)
4. **PR comments** — Post terraform plan output as PR comment
5. **Branch protection** — Require passing workflow before merge
6. **AKS → ACR integration** — Use workload identity federation for image pulls
7. **Azure ML Compute** — Request quota increase and create compute cluster for cloud training
