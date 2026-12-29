#!/usr/bin/env bash
# Sends the ISOs that the publish:<edition> jobs signed to the Telegram group.
# See docs/ci.md#telegram.
# Usage: ci/notify-telegram.sh

set -euo pipefail

# shellcheck source=lib/log.sh
source "$(dirname "$0")/../lib/log.sh"

kind=latest
[[ -z "${CI_COMMIT_TAG:-}" ]] || kind=release

shopt -s nullglob
lines=()
for bundle in mkosi.output/garuda-*.iso.sha256.sigstore.json; do
  name="$(basename "$bundle" .sha256.sigstore.json)"
  [[ "$name" =~ ^garuda-(.+)-linux.*-([0-9]{8})\.iso$ ]] || die "unexpected ISO name $name"

  edition="${BASH_REMATCH[1]}"
  url="https://image-builder.garudalinux.org/$edition/$kind/$name"
  lines+=("• <a href=\"$url\">$edition</a> ${BASH_REMATCH[2]}")
done

if ((${#lines[@]} == 0)); then
  log "No ISO published, nothing to send"
  exit 0
fi

text="$(printf '%s\n' "<b>New Garuda Linux ISOs ($kind)</b>" "" "${lines[@]}" "" "<a href=\"$CI_PIPELINE_URL\">Pipeline</a>")"

# Not printed on success: it describes the group, and the job log is public
response="$(curl -sS --fail-with-body --retry 5 \
  --form-string "chat_id=$TELEGRAM_CHAT_ID" \
  --form-string "parse_mode=HTML" \
  --form-string 'link_preview_options={"is_disabled":true}' \
  --form-string "text=$text" \
  "https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/sendMessage")" || die "Telegram message not sent: $response"

log "Announced ${#lines[@]} ISOs"
