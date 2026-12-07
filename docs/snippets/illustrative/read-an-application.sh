#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/insurance-underwriting-agent/api"
APPLICATION_ID="<application-id>"

curl -sS "$BASE/applications/$APPLICATION_ID" -H "authorization: Bearer $OPERATOR_TOKEN"
curl -sS "$BASE/recommendations/$APPLICATION_ID" -H "authorization: Bearer $OPERATOR_TOKEN"
