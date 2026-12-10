#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?}" "${REGION:?}" "${SERVICE:?}" "${IMAGE:?}" "${RUNTIME_SA:?}"
: "${DEPLOYER_SA:?DEPLOYER_SA must be set}"                      # <<< MOVED to the top, so it fails fast
OBSERVE_SECONDS="${OBSERVE_SECONDS:-120}"
MAX_ERROR_PCT="${MAX_ERROR_PCT:-5}"
MIN_REQUESTS="${MIN_REQUESTS:-10}"
FAIL_RATE="${FAIL_RATE:-0}"

val() { gcloud run services describe "$SERVICE" --region "$REGION" --format="value($1)"; }

PREV_REV=$(val 'status.traffic[0].revisionName')                 
[ -n "$PREV_REV" ] || { echo "No stable revision found"; exit 1; }   
echo "Stable revision: $PREV_REV"

rollback() {
  echo "ROLLBACK: $1"
  gcloud run services update-traffic "$SERVICE" --region "$REGION" --to-revisions "$PREV_REV=100" --quiet
  gcloud run services update-traffic "$SERVICE" --region "$REGION" --remove-tags canary --quiet || true
  exit 1
}

# 1. Deploy the new revision with ZERO traffic and a test tag
gcloud run deploy "$SERVICE" --image "$IMAGE" --region "$REGION" \
  --service-account "$RUNTIME_SA" --no-allow-unauthenticated \
  --no-traffic --tag canary \
  --set-env-vars "APP_ENV=prod,FAIL_RATE=$FAIL_RATE" --quiet

NEW_REV=$(val 'status.latestCreatedRevisionName')                
SERVICE_URL=$(val 'status.url')                                  
CANARY_URL="https://canary---${SERVICE_URL#https://}"            
TOKEN=$(gcloud auth print-identity-token \
  --impersonate-service-account="$DEPLOYER_SA" \
  --audiences="$SERVICE_URL" --include-email)
echo "New revision: $NEW_REV"
echo "Canary URL: $CANARY_URL"                                   

# 2. Smoke-test the tagged URL (no production traffic yet)
curl -fsS -H "Authorization: Bearer $TOKEN" "$CANARY_URL/health" || rollback "smoke test failed"

# 3. Canary steps
for PCT in 10 50 100; do
  REST=$((100 - PCT))
  if [ "$REST" -eq 0 ]; then SPLIT="$NEW_REV=100"; else SPLIT="$NEW_REV=$PCT,$PREV_REV=$REST"; fi
  echo "=== Shifting to ${PCT}% ==="
  gcloud run services update-traffic "$SERVICE" --region "$REGION" --to-revisions "$SPLIT" --quiet

  START=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  END_TS=$(( $(date +%s) + OBSERVE_SECONDS ))
  while [ "$(date +%s)" -lt "$END_TS" ]; do
    curl -s -o /dev/null -H "Authorization: Bearer $TOKEN" "$SERVICE_URL/" || true
    sleep 0.25
  done
  sleep 20   # let request logs arrive

  RESULT=$(gcloud logging read \
    "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"$SERVICE\" AND resource.labels.revision_name=\"$NEW_REV\" AND logName=\"projects/$PROJECT_ID/logs/run.googleapis.com%2Frequests\" AND timestamp>=\"$START\"" \
    --project "$PROJECT_ID" --format='value(httpRequest.status)' --limit=5000 \
    | awk '{t++; if ($1>=500) e++} END {printf "%d %d", t, e+0}')
  read -r TOTAL ERRORS <<< "$RESULT"
  echo "At ${PCT}%: $TOTAL requests, $ERRORS errors on $NEW_REV"

  if [ "$TOTAL" -lt "$MIN_REQUESTS" ]; then rollback "only $TOTAL requests, too few to judge"; fi
  RATE=$(awk -v e="$ERRORS" -v t="$TOTAL" 'BEGIN{printf "%.2f", 100*e/t}')
  if awk -v r="$RATE" -v m="$MAX_ERROR_PCT" 'BEGIN{exit !(r>m)}'; then
    rollback "error rate ${RATE}% exceeds ${MAX_ERROR_PCT}%"
  fi
  echo "At ${PCT}%: error rate ${RATE}% is within limit"
done

gcloud run services update-traffic "$SERVICE" --region "$REGION" --remove-tags canary --quiet
echo "SUCCESS: $NEW_REV is serving 100%. Previous revision $PREV_REV kept for rollback."