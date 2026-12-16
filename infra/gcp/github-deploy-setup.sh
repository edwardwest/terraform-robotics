#!/usr/bin/env bash
# One-time setup so GitHub Actions deploys every merge to main (.github/workflows/deploy.yml).
# Keyless, like the Anatara platform: GitHub proves who it is with Workload Identity Federation, so no
# service account key is ever created or stored. Safe to re-run.
#
# Run once from the repo root in Cloud Shell, signed in as a project owner:
#   infra/gcp/github-deploy-setup.sh [PROJECT_ID]
set -euo pipefail
PROJECT=${1:-terraform-robotics}
REPO=edwardwest/terraform-robotics
REPO_ID=1448713714      # GitHub's numeric id for $REPO (stable across renames)
OWNER_ID=2107236        # GitHub's numeric id for the edwardwest account
POOL=github; PROVIDER=terraform-robotics
SA_NAME=github-deploy; SA=$SA_NAME@$PROJECT.iam.gserviceaccount.com
say() { printf '\n== %s\n' "$*"; }

gcloud config set project "$PROJECT" >/dev/null
NUM=$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')
BUILD_SA=$NUM-compute@developer.gserviceaccount.com   # the account Cloud Build runs as (see setup.sh)

say "APIs"
gcloud services enable iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com \
  cloudbuild.googleapis.com cloudresourcemanager.googleapis.com

say "Deploy service account"
gcloud iam service-accounts describe "$SA" >/dev/null 2>&1 ||
  gcloud iam service-accounts create "$SA_NAME" --display-name="GitHub Actions deploy"
sleep 5
# Start Cloud Build runs, upload the source, read build logs, and run the build as Cloud Build's account.
for ROLE in roles/cloudbuild.builds.editor roles/storage.admin roles/serviceusage.serviceUsageConsumer roles/viewer; do
  gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$SA" --role="$ROLE" --condition=None >/dev/null
done
gcloud iam service-accounts add-iam-policy-binding "$BUILD_SA" \
  --member="serviceAccount:$SA" --role=roles/iam.serviceAccountUser >/dev/null

say "Workload Identity pool and GitHub provider"
gcloud iam workload-identity-pools describe "$POOL" --location=global >/dev/null 2>&1 ||
  gcloud iam workload-identity-pools create "$POOL" --location=global --display-name="GitHub Actions"
gcloud iam workload-identity-pools providers describe "$PROVIDER" --location=global --workload-identity-pool="$POOL" >/dev/null 2>&1 ||
  gcloud iam workload-identity-pools providers create-oidc "$PROVIDER" --location=global --workload-identity-pool="$POOL" \
    --display-name="terraform-robotics repo" --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository_id=assertion.repository_id,attribute.ref=assertion.ref" \
    --attribute-condition="assertion.repository_id == '$REPO_ID' && assertion.repository_owner_id == '$OWNER_ID' && assertion.ref == 'refs/heads/main'"
# Only workflows on main in this repo can act as the deploy account.
gcloud iam service-accounts add-iam-policy-binding "$SA" --role=roles/iam.workloadIdentityUser \
  --member="principalSet://iam.googleapis.com/projects/$NUM/locations/global/workloadIdentityPools/$POOL/attribute.repository_id/$REPO_ID" >/dev/null

say "Done"
echo "Provider: projects/$NUM/locations/global/workloadIdentityPools/$POOL/providers/$PROVIDER"
echo "Service account: $SA"
echo "These match .github/workflows/deploy.yml; merges to main in $REPO now deploy automatically."
