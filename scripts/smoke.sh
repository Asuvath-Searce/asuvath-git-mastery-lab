#!/usr/bin/env bash
set -euo pipefail
SERVICE="$1"
URL=$(gcloud run services describe "$SERVICE" --region "$REGION" --format='value(status.url)')
echo "SERVICE=$SERVICE URL=[$URL]"
TOKEN=$(gcloud auth print-identity-token \
  --impersonate-service-account="$DEPLOYER_SA" \
  --audiences="$URL" --include-email)
curl -sS -i -H "Authorization: Bearer $TOKEN" "$URL/healthz"
curl -fsS -H "Authorization: Bearer $TOKEN" "$URL/healthz"
curl -fsS -H "Authorization: Bearer $TOKEN" "$URL/"
echo "Smoke test passed for $SERVICE"