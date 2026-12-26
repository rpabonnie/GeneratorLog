#!/usr/bin/env bash
# Run only in the approved azure-production job. No resource or DB changes.
set -euo pipefail
umask 077

rg=generatorlog-rg
api=generatorlog-api
web=generatorlog
api_url=https://generatorlog-api.azurewebsites.net
web_url=https://generatorlog.azurewebsites.net
release="${RUNNER_TEMP:?}/generatorlog-release"

# Inspect only application identity, start configuration, and Key Vault reference
# status. Never retrieve secret values or publish credentials.
subscription=$(az account show --query id -o tsv --only-show-errors)
[[ "$subscription" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || { echo "Cannot verify Azure subscription"; exit 1; }
expected_plan="/subscriptions/$subscription/resourceGroups/$rg/providers/Microsoft.Web/serverfarms/generatorlog-plan"
for app in "$api" "$web"; do
  # CLI versions have returned two different names for the same ARM property.
  plan=$(az webapp show -g "$rg" -n "$app" --query 'appServicePlanId || serverFarmId' -o tsv --only-show-errors)
  [[ "${plan,,}" == "${expected_plan,,}" ]] || { echo "Unexpected or missing plan for $app"; exit 1; }
  host=$(az webapp show -g "$rg" -n "$app" --query defaultHostName -o tsv --only-show-errors)
  [[ "$host" == "$app.azurewebsites.net" ]] || { echo "Unexpected hostname for $app"; exit 1; }
done
api_id=$(az webapp show -g "$rg" -n "$api" --query id -o tsv --only-show-errors)
secret_status=$(az rest --method get \
  --url "https://management.azure.com${api_id}/config/configreferences/appsettings/SESSION_SECRET?api-version=2024-11-01" \
  --query 'properties.status' -o tsv --only-show-errors)
[[ "$secret_status" == Resolved ]] || { echo "Stop: the API SESSION_SECRET Key Vault reference was not verified as resolved."; exit 1; }
echo "Azure access and session-secret reference verified."

retry() {
  local attempts=$1 i
  shift
  for ((i=1; i<=attempts; i++)); do
    if "$@"; then return 0; fi
    if ((i < attempts)); then
      echo "Retrying $1 after attempt $i/$attempts" >&2
      sleep 10
    fi
  done
  return 1
}

check_api() {
  local code
  curl -fsS --connect-timeout 8 --max-time 35 "$api_url/health" | jq -e '.status == "ok" and .environment == "production"' >/dev/null || return 1
  code=$(curl -sS --connect-timeout 8 --max-time 35 -o /dev/null -w '%{http_code}' "$api_url/api/auth/me") || return 1
  [[ "$code" == 401 ]]
}

check_web() {
  curl -fsS --connect-timeout 8 --max-time 35 "$web_url/login" | grep -F '<title>Generator Log</title>' >/dev/null
}

# Refuse to change an already unhealthy release. Reads do not create sessions or log entries.
echo "Checking the existing API and web app (allowing for cold starts)."
if ! retry 3 check_api; then
  echo "Stop: the existing API smoke checks did not pass."
  exit 1
fi
if ! retry 3 check_web; then
  echo "Stop: the existing web smoke check did not pass."
  exit 1
fi
echo "Existing production smoke checks passed."
scratch=$(mktemp -d "${RUNNER_TEMP}/generatorlog-rollback.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
# The existing wwwroot archives stay only on this ephemeral runner, never in
# logs, Actions artifact storage, or Git. Abort unless both can be restored.
token=$(az account get-access-token --query accessToken -o tsv --only-show-errors)
for app in "$api" "$web"; do
  curl -fsS --retry 1 --connect-timeout 10 --max-time 350 \
    -H "Authorization: Bearer $token" \
    "https://$app.scm.azurewebsites.net/api/zip/site/wwwroot/" \
    -o "$scratch/$app.zip"
  unzip -tq "$scratch/$app.zip" >/dev/null
  unzip -p "$scratch/$app.zip" package.json | jq -e '.name | type == "string"' >/dev/null
  echo "Captured and checked the rollback ZIP for $app."
done
unset token
unzip -p "$scratch/$api.zip" dist/index.js >/dev/null
unzip -p "$scratch/$web.zip" dist/index.html | grep -F '<title>Generator Log</title>' >/dev/null

deploy() {
  az webapp deploy -g "$rg" -n "$1" --src-path "$2" --type zip \
    --clean true --restart true --track-status true --timeout 240000 \
    --only-show-errors -o none
}


check_new_api() {
  local code
  check_api || return 1
  code=$(curl -sS --connect-timeout 8 --max-time 35 -o /dev/null -w '%{http_code}' "$api_url/api/api-keys/0/qrcode") || return 1
  [[ "$code" == 404 ]]
}

check_new_web() {
  check_web || return 1
  curl -fsS --connect-timeout 8 --max-time 35 "$web_url/login" | grep -F "$entry" >/dev/null
}

if [[ "${DO_DEPLOY:-false}" != true ]]; then
  echo "Readiness check passed; both rollback archives verified. Nothing was deployed."
  exit 0
fi
entry=$(unzip -p "$release/generatorlog-web.zip" dist/index.html | sed -nE 's/.*src="(\/assets\/index-[A-Za-z0-9_-]+\.js)".*/\1/p')
[[ -n "$entry" ]]
api_changed=false
web_changed=false
rollback() {
  local restored=true
  if "$web_changed"; then deploy "$web" "$scratch/$web.zip" || restored=false; fi
  if "$api_changed"; then deploy "$api" "$scratch/$api.zip" || restored=false; fi
  if "$restored" && retry 5 check_api && retry 5 check_web; then
    echo "Release failed; restored the previous application files and confirmed both endpoints."
  else
    echo "::error::Release and rollback checks failed. Inspect Azure deployment status."
  fi
  exit 1
}

api_changed=true
deploy "$api" "$release/generatorlog-api.zip" && retry 5 check_new_api || rollback
web_changed=true
deploy "$web" "$release/generatorlog-web.zip" && retry 5 check_new_web && retry 5 check_new_api || rollback
echo "Both Azure apps published; live API, retired route, login page, and new frontend asset verified."
