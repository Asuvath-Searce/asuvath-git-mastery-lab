#!/usr/bin/env bash
set -euo pipefail
SERVICE="$1"
URL=$(gcloud run services describe "$SERVICE" --region "$REGION" --format='value(status.url)')
TOKEN=$(gcloud auth print-identity-token --audiences="$URL")
curl -fsS -H "Authorization: Bearer $TOKEN" "$URL/healthz"
curl -fsS -H "Authorization: Bearer $TOKEN" "$URL/"
echo "Smoke test passed for $SERVICE"