import mlflow
import mlflow.sklearn
from sklearn.datasets import load_iris
from sklearn.model_selection import train_test_split
from sklearn.ensemble import RandomForestClassifier
import os
from sklearn.metrics import accuracy_score, precision_score, recall_score

MODEL_NAME = "iris-classifier"
TRACKING_URI = os.environ.get(
    "MLFLOW_TRACKING_URI",
    "azureml://southeastasia.api.azureml.ms/mlflow/v1.0/subscriptions/7d5c342f-6747-4ff7-b08c-e11900a922e8/resourceGroups/rg-mlops-dev/providers/Microsoft.MachineLearningServices/workspaces/mlw-dev-v4",
)

def main():
    mlflow.set_tracking_uri(TRACKING_URI)
    mlflow.set_experiment("iris-experiment")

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

        # Log the model with an input example so the signature is inferred
        mlflow.sklearn.log_model(
            sk_model=model,
            artifact_path="model",
            registered_model_name=MODEL_NAME,
            input_example=X_train[:5],
        )

        print(f"Run ID: {run.info.run_id}")
        print(f"Accuracy: {accuracy:.4f}")


if __name__ == "__main__":
    main()  