# ML Training & Model Registry

## Overview

End-to-end ML training pipeline: local experiment tracking → Azure ML remote tracking → model registry with versioning and stage promotion. Trains an Iris classifier (Random Forest) and registers it as a named model.

## What We Built

```
ml/
├── train.py       ← Training script + model registration (Azure ML tracking)
├── promote.py     ← Stage promotion (Staging → Production)
├── conda.yml      ← Conda env spec
└── pipeline.yml   ← Pipeline spec (for Azure ML later)
```

---

## Core Concepts

### Experiment Tracking vs Model Registry

**Experiment tracking** = logging rows. Every training run produces a row with params, metrics, and artifacts.

**Model registry** = a catalog of named models with versions and stages. This is the governance layer that separates a hobby project from a real MLOps system.

```
iris-classifier
├── Version 1  →  Archived
├── Version 2  →  Staging
└── Version 3  →  Production   ← what serving uses
```

When you deploy, you don't say "deploy run abc123." You say "deploy whatever is in Production." Promote a new model by moving a tag — no code change, no redeploy of the pipeline.

### Versions vs Stages/Aliases

**Versions — immutable snapshots**

Every `log_model(registered_model_name="...")` creates a new, immutable version. Versions are never overwritten. Retraining = new version, not a replacement.

```
iris-classifier
├── Version 1   ← trained today at 10:00 (accuracy 0.96)
├── Version 2   ← trained today at 11:00 (accuracy 0.97)
└── Version 3   ← trained tomorrow (accuracy 0.95)
```

**Stages / Aliases — movable pointers**

A pointer attached to one version at a time.

- Old system (stages): `Staging`, `Production`, `Archived` — one stage per version
- New system (aliases): `@champion`, `@challenger`, `@canary`, `@latest` — multiple aliases per version

```
iris-classifier
├── Version 1   @champion  ← currently serving
├── Version 2   @challenger
└── Version 3
```

**Typical real-world workflow:**
```
Step 1: Train → creates Version N
Step 2: Auto-evaluate → if metrics pass threshold, tag @challenger
Step 3: Manual approval → move @champion from Version N-1 → Version N
Step 4: Serving system reloads from models:/iris-classifier@champion
Step 5: Old version stays archived; rollback = move @champion back
```

### MLflow is client/server architecture

The client (`train.py`) doesn't care where the server is. Swapping `set_tracking_uri()` is enough to move from local to cloud. Same code, same API.

---

## Phase A — Local MLflow

### `ml/train.py` (Phase A version)

```python
import mlflow
import mlflow.sklearn
from sklearn.datasets import load_iris
from sklearn.model_selection import train_test_split
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score, precision_score, recall_score

MODEL_NAME = "iris-classifier"

def main():
    mlflow.sklearn.autolog()

    data = load_iris()
    X, y = data.data, data.target

    X_train, X_test, y_train, y_test = train_test_split(
        X, y, test_size=0.2, random_state=42
    )

    params = {
        "n_estimators": 100,
        "max_depth": 5,
        "random_state": 42,
    }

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

        mlflow.sklearn.log_model(
            sk_model=model,
            name="model",
            registered_model_name=MODEL_NAME,
        )

if __name__ == "__main__":
    main()
```

**Key:** `registered_model_name=MODEL_NAME` tells MLflow to register the model, not just log an artifact.

### `ml/promote.py`

```python
from mlflow.tracking import MlflowClient

MODEL_NAME = "iris-classifier"
VERSION = 2
STAGE = "Staging"    # or "Production" or "Archived"

client = MlflowClient()
client.transition_model_version_stage(
    name=MODEL_NAME,
    version=VERSION,
    stage=STAGE,
)
print(f"Promoted {MODEL_NAME} v{VERSION} to {STAGE}")
```

### Phase A Commands

```powershell
python ml/train.py
mlflow ui --workers 1          # http://127.0.0.1:5000 → Models tab
python ml/promote.py           # Promote version to Staging
```

---

## Phase B — Azure ML Remote Tracking

**Goal:** Log training runs and register models in Azure ML Workspace from a local Python script. No compute cluster needed = free.

**Key insight:** Same code, same API — only the tracking URI changes.

### Prerequisites

**1. Workspace rename:** Azure ML soft-deletes workspaces for 14 days. `mlw-dev-v2` was blocked → renamed to `mlw-dev-v3` in `machine_learning.tf`.

**2. Targeted apply** (skip AKS/ACR/Postgres to avoid cost):
```powershell
terraform apply "-target=azurerm_resource_group.rg" "-target=azurerm_application_insights.appinsights" "-target=azurerm_key_vault.kv" "-target=azurerm_storage_account.mlstorage" "-target=azurerm_machine_learning_workspace.mlw"
```

**3. Install Azure ML MLflow plugin:**
```powershell
pip install azureml-mlflow
```

### Tracking URI

```powershell
az ml workspace show --name mlw-dev-v3 --resource-group rg-mlops-dev --query mlflow_tracking_uri -o tsv
```

Format:
```
azureml://<region>.api.azureml.ms/mlflow/v1.0/subscriptions/<sub-id>/resourceGroups/<rg>/providers/Microsoft.MachineLearningServices/workspaces/<workspace>
```

Authentication: `azureml-mlflow` uses `DefaultAzureCredential` — picks up `az login` session automatically. No secrets needed.

### `ml/train.py` (Phase B — Final Working Version)

```python
import mlflow
import mlflow.sklearn
from sklearn.datasets import load_iris
from sklearn.model_selection import train_test_split
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score, precision_score, recall_score

MODEL_NAME = "iris-classifier"
TRACKING_URI = "azureml://southeastasia.api.azureml.ms/mlflow/v1.0/subscriptions/.../workspaces/mlw-dev-v3"

def main():
    mlflow.set_tracking_uri(TRACKING_URI)
    mlflow.set_experiment("iris-experiment")

    data = load_iris()
    X, y = data.data, data.target
    X_train, X_test, y_train, y_test = train_test_split(X, y, test_size=0.2, random_state=42)

    params = {"n_estimators": 100, "max_depth": 5, "random_state": 42}

    with mlflow.start_run() as run:
        mlflow.log_params(params)
        model = RandomForestClassifier(**params)
        model.fit(X_train, y_train)

        y_pred = model.predict(X_test)
        mlflow.log_metric("accuracy", accuracy_score(y_test, y_pred))
        mlflow.log_metric("precision", precision_score(y_test, y_pred, average="weighted"))
        mlflow.log_metric("recall", recall_score(y_test, y_pred, average="weighted"))

        mlflow.sklearn.log_model(
            sk_model=model,
            artifact_path="model",
            registered_model_name=MODEL_NAME,
            input_example=X_train[:5],
        )

        print(f"Run ID: {run.info.run_id}")

if __name__ == "__main__":
    main()
```

### Final Verified Output

```
Successfully registered model 'iris-classifier'.
Created version '1' of model 'iris-classifier'.
Run ID: d2ad6524-6a7f-4a36-8a01-5e549cbc2205
Accuracy: 1.0000
```

Run visible in Azure ML Studio under experiment `iris-experiment`. Model `iris-classifier` v1 in the Azure ML Model Registry.

### Verify

```powershell
python -c "import mlflow; import azureml.mlflow; print(mlflow.__version__)"
```

---

## Errors Faced & Fixes

| # | Error | Root Cause | Fix |
|---|-------|-----------|-----|
| 1 | Soft-deleted workspace exists | Azure ML keeps workspaces in soft-delete for 14 days after destroy | Renamed `mlw-dev-v2` → `mlw-dev-v3` in `machine_learning.tf` |
| 2 | Too many command line arguments / Invalid target | PowerShell splits unquoted `-target=foo.bar` on the dot | Wrapped each target in `"quotes"` |
| 3 | WinError 32: mlflow.exe in use | Old `mlflow ui` server still running | `Get-Process ... \| Stop-Process -Force` |
| 4 | Ignoring invalid distribution ~lflow-skinny / ~rotobuf | Interrupted pip install left corrupted `~...` folders | `Remove-Item "...\site-packages\~*" -Recurse -Force` |
| 5 | 404 on `/api/2.0/mlflow/logged-models` | MLflow 3.x uses a newer API endpoint Azure ML doesn't support | Downgraded to `mlflow<=2.16.2` |
| 6 | `ModuleNotFoundError: azureml_mlflow` | Package name (`azureml-mlflow`) ≠ import name (`azureml.mlflow`) | Fixed the verify command's import |
| 7 | `log_model()` got unexpected kwarg `name` | `name=` is MLflow 3.x API; 2.x uses `artifact_path=` | Renamed the argument |
| 8 | `Resource Conflict: .../model/model.pkl already exists` | `autolog()` and explicit `log_model()` both wrote to `model/` | Removed `autolog()`, logged everything manually |
| 9 | sklearn compatibility warning | MLflow 2.16 supports sklearn ≤ 1.5.1, we had 1.9.0 | `pip install "scikit-learn==1.5.1"` |
| 10 | Could not log all inputs as datasets: CREATE can't modify existing entity | Azure ML quirk with MLflow dataset auto-logging | Disappeared once we removed `autolog()` |
| 11 | "Restricted resource from unauthorized network" in browser | Azure ML defaults `public_network_access = Disabled` — Python script worked (az login identity) but browser from home IP was blocked | `az ml workspace update --name mlw-dev-v3 --resource-group rg-mlops-dev --public-network-access Enabled --network-acls none` |

**Error #11 deep dive:** The `--set public_network_access=Enabled` flag doesn't work with Azure ML CLI. It requires the explicit `--public-network-access Enabled` flag combined with `--network-acls none` (which clears any IP whitelist).

---

## The Underlying Pattern

Every error was a **version mismatch** or a **state mismatch** between local and cloud:

- MLflow 3 vs 2 → wrong API endpoint
- sklearn 1.9 vs 1.5 → autolog unsupported
- Soft-deleted workspace → Azure state stuck
- Corrupted `~...` folders → local pip state stuck
- Duplicate artifacts → two logging paths wrote to the same location

**This is exactly what "MLOps engineering" is:** keeping local and cloud state in sync across a stack of tools that version independently. Your ability to debug these is the actual job skill.

---

## Version Pinning (requirements.txt)

Cloud providers lag behind the latest ML libraries. Pin everything:

```
mlflow<=2.16.2
azureml-mlflow
scikit-learn==1.5.1
xgboost<=2.1.1
```

---

## Key Lessons (Portfolio-Ready)

1. **Version pinning is critical in MLOps.** Cloud providers lag behind the latest ML libraries.
2. **MLflow 2.x vs 3.x are not interchangeable with Azure ML.** Read the plugin's supported versions.
3. **Autolog is convenient but opaque.** Explicit logging gives you control and prevents conflicts.
4. **Azure soft-delete is a real operational trap.** Always design workspace names with a version suffix, or purge programmatically.
5. **PowerShell ≠ bash.** Arguments behave differently. Quote anything with dots, equals, or brackets.
6. **Infrastructure-as-code lets you apply selectively.** `-target` saved us from spending money on AKS just to test ML logging.
7. **Local training + remote tracking is a legitimate production pattern.** Many teams train locally or in CI and only log to a central registry.

---

## Cost Status

- ML Workspace, Key Vault, Storage, Application Insights: $0 when idle
- No AKS, no compute cluster, no PostgreSQL running
- Only cost = storage usage (negligible, less than a cent)

### Cleanup

```powershell
az group delete --name rg-mlops-dev --yes --no-wait
```

### `terraform destroy` vs `az group delete`

| Aspect | `terraform destroy` | `az group delete` |
|--------|--------------------|--------------------|
| Correctness | Proper IaC way | Brute force |
| Speed | Slower (resource by resource) | Faster (whole RG at once) |
| State file | Updated cleanly — knows nothing exists | Becomes stale — thinks resources still exist |
| Soft-delete | Workspace still soft-deleted (Azure does that regardless) | Same — still soft-deleted |
| Failure modes | Can fail midway (Key Vault purge protection, AKS stopped state) | Almost never fails |

**When to use which:**
- `terraform destroy` when you want clean state for the next `terraform apply`
- `az group delete` when you just want everything gone fast and don't care about state (e.g., end of a learning session, cleanup before bed)

**Gotcha:** If you use `az group delete`, your Terraform state still references resources that no longer exist. Next `terraform plan` will show them as "to destroy" but they're already gone. Fix: `terraform refresh` or just `terraform apply` (Terraform handles missing resources gracefully).

---

## Skills Demonstrated

- **MLflow experiment tracking** — params, metrics, artifact logging (local + remote)
- **MLflow model registry** — registering models, versioning, stage transitions
- **Version vs stage/alias distinction** — immutable versions vs movable pointers
- **Azure ML integration** — tracking URI, MLflow plugin, DefaultAzureCredential
- **Version pinning** — managing compatible dependency versions across local/cloud
- **Selective infrastructure apply** — `-target` for cost control during development
- **Debugging state mismatches** — soft-delete, pip corruption, API version conflicts
- **Azure ML network security** — public network access defaults, CLI flags for enabling browser access

---

## Phase C — GitHub Actions Automated Training

**Goal:** Automate the same `train.py` via GitHub Actions using OIDC. On push to main, the pipeline trains and registers the model without manual intervention.

### What Changed

1. **Workspace renamed to v4** — `mlw-dev-v3` was soft-deleted (14-day lock). Renamed to `mlw-dev-v4` in `machine_learning.tf:45`.

2. **Public network access enabled** — Added `public_network_access_enabled = true` to `machine_learning.tf:51`. This fixes the "restricted resource from unauthorized network location" error at the source.

3. **Pinned dependencies in `ml/requirements.txt`** — Cloud runners install latest versions by default, which break Azure ML integration. Pins prevent this:

```
mlflow==2.16.2
azureml-mlflow==1.62.0.post6
scikit-learn==1.5.1
xgboost==2.1.1
pandas==2.3.3
numpy
```

4. **Refactored `train.py` to use environment variable** — Decouples code from workspace name:

```python
TRACKING_URI = os.environ.get(
    "MLFLOW_TRACKING_URI",
    "azureml://southeastasia.api.azureml.ms/mlflow/v1.0/subscriptions/.../workspaces/mlw-dev-v4",
)
```

5. **Created `.github/workflows/train.yml`** — Training workflow:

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

6. **Added `MLFLOW_TRACKING_URI` as GitHub secret** — Retrieved via:

```powershell
az ml workspace show --name mlw-dev-v4 --resource-group rg-mlops-dev --query mlflow_tracking_uri -o tsv
```

### Verified Output

```
Successfully registered model 'iris-classifier'.
Created version '1' of model 'iris-classifier'.
Run ID: 49b074c7-af76-42e1-ae8e-a40dee07bc2c
Accuracy: 1.0000
```

Model visible in Azure ML Studio under experiment `iris-experiment`. Model `iris-classifier` v1 registered.

### Verify

```powershell
# Check workspace details
az ml workspace show --name mlw-dev-v4 --resource-group rg-mlops-dev --query "{name:name, publicAccess:public_network_access, uri:mlflow_tracking_uri}" -o json

# List registered models
az ml model list --workspace-name mlw-dev-v4 --resource-group rg-mlops-dev --query "[].{Name:name, Version:version, Created:creation_context.created_at}" -o table
```

### The Full Loop

```
git push
   ↓
GitHub Actions triggers
   ↓
OIDC auth (no secrets stored)
   ↓
pip install pinned deps
   ↓
python ml/train.py
   ↓
MLflow logs to Azure ML
   ↓
Model registers as new version
   ↓
Visible in ML Studio
```

Zero manual intervention after `git push`. That's a real, working MLOps pipeline.

---

## Skills Demonstrated

- **MLflow experiment tracking** — params, metrics, artifact logging (local + remote)
- **MLflow model registry** — registering models, versioning, stage transitions
- **Version vs stage/alias distinction** — immutable versions vs movable pointers
- **Azure ML integration** — tracking URI, MLflow plugin, DefaultAzureCredential
- **Version pinning** — managing compatible dependency versions across local/cloud
- **Selective infrastructure apply** — `-target` for cost control during development
- **Debugging state mismatches** — soft-delete, pip corruption, API version conflicts
- **Azure ML network security** — public network access defaults, CLI flags for enabling browser access
- **GitHub Actions CI/CD** — OIDC auth, automated training, pinned dependencies
- **Environment variable decoupling** — code works locally and in CI without changes
