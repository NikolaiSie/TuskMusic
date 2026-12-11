#!/bin/sh
# One-time Google Cloud setup for Tusk's server. Run it once, signed in to gcloud as the
# project's owner, with the Firebase project's ID:
#
#   PROJECT=<firebase-project-id> sh scripts/setup-gcp.sh
#
# It makes:
# - tusk, an Artifact Registry repository for the server's images, keeping the newest five
# - tusk-api, the identity the server runs as: it can read its two secrets and nothing else
# - two secrets, the Neon connection string and the /analytics password (it asks for both)
# - keyless sign-in for GitHub Actions on pushes to main, as tusk-deployer, which can push
#   images and deploy the service
# and prints the repository variables .github/workflows/ci.yml needs. The service itself is
# created by the first deploy from main.
set -eu

: "${PROJECT:?Set PROJECT to the Google Cloud project ID, which is the Firebase project ID.}"
REGION="${REGION:-us-east4}"
GITHUB_REPO="${GITHUB_REPO:-NikolaiSie/TuskMusic}"

g() { gcloud --project "$PROJECT" --quiet "$@"; }

trap 'stty echo 2>/dev/null || true' EXIT INT TERM
ask() { # ask <prompt>: read a line without showing it
    printf '%s: ' "$1" >&2
    stty -echo
    IFS= read -r answer
    stty echo
    printf '\n' >&2
    if [ -z "$answer" ]; then
        echo "Nothing entered; stopping." >&2
        exit 1
    fi
    printf '%s' "$answer"
}

number=$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')
api="tusk-api@$PROJECT.iam.gserviceaccount.com"
deployer="tusk-deployer@$PROJECT.iam.gserviceaccount.com"
pool="projects/$number/locations/global/workloadIdentityPools/github"

echo "Asking first, so nothing is half made if you stop here."
database_url=$(ask "Neon connection string (Connect > the direct one, not pooled)")
# Neon gives postgresql://...; SQLAlchemy has to be told to use psycopg 3.
database_url=$(printf '%s' "$database_url" | sed -E 's#^postgres(ql)?(\+[a-z0-9]+)?://#postgresql+psycopg://#')
analytics_password=$(ask "A password for /analytics (any username works with it)")

echo "Turning on the APIs (a minute)..."
g services enable run.googleapis.com artifactregistry.googleapis.com \
    secretmanager.googleapis.com iam.googleapis.com iamcredentials.googleapis.com \
    sts.googleapis.com

echo "Image repository..."
g artifacts repositories create tusk --repository-format=docker --location="$REGION" \
    --description="Tusk server images"
# Each image is about 0.6 GB: keep the five newest (the live one and a few to roll back to).
policy=$(mktemp)
cat > "$policy" <<'POLICY'
[
  {"name": "keep-last-5", "action": {"type": "Keep"}, "mostRecentVersions": {"keepCount": 5}},
  {"name": "delete-the-rest", "action": {"type": "Delete"}, "condition": {"tagState": "any"}}
]
POLICY
g artifacts repositories set-cleanup-policies tusk --location="$REGION" --policy="$policy" \
    --no-dry-run > /dev/null
rm -f "$policy"

echo "Service accounts..."
g iam service-accounts create tusk-api --display-name="Tusk server (Cloud Run)"
g iam service-accounts create tusk-deployer --display-name="Tusk deploys (GitHub Actions)"
sleep 15 # a new service account takes a moment to be visible to IAM

echo "Secrets..."
printf '%s' "$database_url" | g secrets create tusk-database-url --data-file=-
printf '%s' "$analytics_password" | g secrets create tusk-analytics-password --data-file=-
for secret in tusk-database-url tusk-analytics-password; do
    g secrets add-iam-policy-binding "$secret" \
        --member="serviceAccount:$api" --role=roles/secretmanager.secretAccessor > /dev/null
done

echo "GitHub Actions sign-in..."
g iam workload-identity-pools create github --location=global --display-name="GitHub Actions"
g iam workload-identity-pools providers create-oidc github --location=global \
    --workload-identity-pool=github --display-name="GitHub" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.ref=assertion.ref" \
    --attribute-condition="assertion.repository == '$GITHUB_REPO' && assertion.ref == 'refs/heads/main'"
g iam service-accounts add-iam-policy-binding "$deployer" \
    --role=roles/iam.workloadIdentityUser \
    --member="principalSet://iam.googleapis.com/$pool/attribute.repository/$GITHUB_REPO" > /dev/null

echo "What the deployer may do..."
# Deploy the service and make it public (the API checks sign-in itself).
g projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$deployer" \
    --role=roles/run.admin --condition=None > /dev/null
# Push images to the one repository.
g artifacts repositories add-iam-policy-binding tusk --location="$REGION" \
    --member="serviceAccount:$deployer" --role=roles/artifactregistry.writer > /dev/null
# Run the service as tusk-api.
g iam service-accounts add-iam-policy-binding "$api" \
    --member="serviceAccount:$deployer" --role=roles/iam.serviceAccountUser > /dev/null

cat <<EOF

Done. Now set the repository variables (not secrets: none of them is secret):

  gh variable set GCP_PROJECT --repo $GITHUB_REPO --body "$PROJECT"
  gh variable set GCP_REGION --repo $GITHUB_REPO --body "$REGION"
  gh variable set GCP_WORKLOAD_IDENTITY_PROVIDER --repo $GITHUB_REPO --body "$pool/providers/github"

The next push to main deploys. Then put the service's URL in
ios/Elephant/Services/APIConfig.swift:

  gcloud run services describe tusk-api --project $PROJECT --region $REGION --format='value(status.url)'
EOF
