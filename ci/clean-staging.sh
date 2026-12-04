#!/usr/bin/env bash
# Removes the ISO staging directories /publish/iso/<edition>/staging/<pipeline>
# of every pipeline that no longer runs, also after a failure or a cancel.
# Directories of running pipelines stay, their openqa: and publish: jobs need them.
# The pipeline status comes from the GitLab API: with CI_JOB_TOKEN when the
# project grants it READ_PIPELINES, otherwise with STAGING_API_TOKEN (read_api).
# Usage: ci/clean-staging.sh [root], default /publish/iso

set -euo pipefail

# shellcheck source=lib/log.sh
source "$(dirname "$0")/../lib/log.sh"

root="${1:-/publish/iso}"
api="$CI_API_V4_URL/projects/$CI_PROJECT_ID/pipelines"
response="$(mktemp)"
trap 'rm -f "$response"' EXIT

# A 404 means a deleted pipeline only with a token that can read pipelines at
# all, so the token has to read the running pipeline first
headers=("JOB-TOKEN: $CI_JOB_TOKEN")
[[ -z "${STAGING_API_TOKEN:-}" ]] || headers+=("PRIVATE-TOKEN: $STAGING_API_TOKEN")

header=""
for candidate in "${headers[@]}"; do
  if [[ "$(curl -sS -o /dev/null -w '%{http_code}' --header "$candidate" "$api/$CI_PIPELINE_ID")" == 200 ]]; then
    header="$candidate"
    break
  fi
done

[[ -n "$header" ]] ||
  die "no token can read pipelines: grant the job token READ_PIPELINES or set STAGING_API_TOKEN (read_api)"

pipeline_status() {
  local code
  code="$(curl -sS -o "$response" -w '%{http_code}' --header "$header" "$api/$1")" || return 1

  case "$code" in
    200) python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["status"])' "$response" ;;
    404) echo deleted ;;
    *) return 1 ;;
  esac
}

failed=0
removed=0
for dir in "$root"/*/staging/*/; do
  [[ -d "$dir" ]] || continue

  id="$(basename "$dir")"
  [[ "$id" =~ ^[0-9]+$ ]] || continue

  if ! status="$(pipeline_status "$id")"; then
    warn "status of pipeline $id unknown, keeping $dir"
    failed=1
    continue
  fi

  case "$status" in
    created | waiting_for_resource | preparing | pending | running | scheduled | canceling)
      log "Keeping $dir: pipeline $id is $status"
      ;;
    *)
      rm -rf -- "${dir:?}"
      log "Removed $dir: pipeline $id is $status"
      removed=$((removed + 1))
      ;;
  esac
done

log "Removed $removed staging directories"
((failed == 0)) || die "some staging directories were kept because their pipeline status is unknown"
