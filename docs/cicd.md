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
│           ├── terraform fmt -check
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
  id-token: write    # CRITICAL: Allows GitHub to generate OIDC tokens
  contents: read      # Checkout code
```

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
| fmt check | `terraform fmt -check` | Fail if .tf files aren't formatted |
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

### Issue 5: Node.js 20 Deprecation Warnings (Non-Blocking)

**Observation:**
```
Node.js 20 actions are deprecated.
```

**Cause:**
GitHub Actions is migrating from Node 20 to Node 24. Some actions (`checkout@v3`, `setup-terraform@v2`, `azure/login@v1`) still use Node 20.

**Impact:** Warnings only — no functional impact. Action authors will update their actions to Node 24.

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
| Terraform fmt -check | Pass | After local `terraform fmt` |
| Terraform Init | Pass | Providers downloaded |
| Terraform Validate | Pass | Config is valid |
| Terraform Plan | Pass | Shows planned changes |

---

## Skills Demonstrated

- **GitHub Actions** — CI/CD workflow design, triggers, permissions, secrets management
- **Azure OIDC Authentication** — Passwordless CI/CD, federated identity credentials
- **Azure AD App Registration** — Service principals, RBAC, federated credentials
- **Terraform CI/CD** — fmt, init, validate, plan in automated pipeline
- **Security best practices** — No stored secrets, OIDC federation, least-privilege scope
- **Debugging** — PowerShell JSON handling, OIDC subject matching, provider versioning
- **Infrastructure as Code validation** — Automated plan on every PR

---

## Next Steps

1. **Terraform Apply workflow** — Separate job with approval gates for production
2. **State backend** — Move state to Azure Storage (currently local)
3. **PR comments** — Post terraform plan output as PR comment
4. **Branch protection** — Require passing workflow before merge
5. **AKS → ACR integration** — Use workload identity federation for image pulls
