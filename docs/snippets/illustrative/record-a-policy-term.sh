#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/insurance-underwriting-agent/api"

# 200 with the term id, 422 when the application has no approved record, 429 when the install holds 500 terms.
curl -sS -X POST "$BASE/policies" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d '{"policy_id":"<policy-id>","application_id":"<application-id>","line":"pc","state_code":"CA","effective_at":"2026-07-01T00:00:00Z","term_end_at":"2027-06-30T00:00:00Z","status":"active"}'
