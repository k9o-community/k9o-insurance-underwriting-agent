#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/insurance-underwriting-agent/api"
APPLICATION_ID="<application-id>"

curl -sS -X POST "$BASE/applications/$APPLICATION_ID/run" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d '{"line":"pc","applicant_name":"Jane Roe","state_code":"CA","coverage_amount":250000,"risk_factors":[{"name":"Prior claim","severity":"medium","notes":"One water-damage claim in 2023"}],"supporting_data":{"credit_score":712,"claims_history":["One water-damage claim in 2023"]}}'
