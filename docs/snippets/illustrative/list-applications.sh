#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/insurance-underwriting-agent/api"

# Optional query: limit (1 to 500, default 50), stage, cursor (the next_cursor of the previous page).
curl -sS "$BASE/applications?limit=50" -H "authorization: Bearer $OPERATOR_TOKEN"
