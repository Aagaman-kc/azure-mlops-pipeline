from mlflow.tracking import MlflowClient

MODEL_NAME = "iris-classifier"
VERSION = 1          # change to promote a different version
STAGE = "Staging"    # or "Production" or "Archived"

client = MlflowClient()
client.transition_model_version_stage(
    name=MODEL_NAME,
    version=VERSION,
    stage=STAGE,
)
print(f"Promoted {MODEL_NAME} v{VERSION} to {STAGE}")