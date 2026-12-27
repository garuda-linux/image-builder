#!/usr/bin/env bash
# Prints the kernel and systemd versions of the repositories that publish:uki has not published yet.
# Prints nothing while linux-garuda and linux-garuda-eac differ, garuda-uki needs both in one version.
# Usage: ci/uki-outdated.sh

set -euo pipefail

# shellcheck source=lib/log.sh
source "$(dirname "$0")/../lib/log.sh"

registry="$CI_API_V4_URL/projects/$CI_PROJECT_ID/packages/generic"
garuda_db="https://geo-mirror.chaotic.cx/garuda/x86_64/garuda.db"
core_db="https://geo.mirror.pkgbuild.com/core/os/x86_64/core.db"

repo_version() {
  curl -fsSL --retry 5 "$1" | bsdtar -tf - | sed -nE "s|^$2-([0-9][^/-]*-[^/-]+)/\$|\1|p"
}

published() {
  local code
  code="$(curl -sS --retry 5 -o /dev/null -w '%{http_code}' --header "JOB-TOKEN: $CI_JOB_TOKEN" "$registry/$1")"

  case "$code" in
    2?? | 3??) return 0 ;;
    404) return 1 ;;
    *) die "cannot tell whether $1 exists (HTTP $code)" ;;
  esac
}

kernel="$(repo_version "$garuda_db" linux-garuda)"
eac="$(repo_version "$garuda_db" linux-garuda-eac)"
systemd="$(repo_version "$core_db" systemd)"

[[ -n "$kernel" && -n "$eac" && -n "$systemd" ]] ||
  die "no version for linux-garuda ('$kernel'), linux-garuda-eac ('$eac') or systemd ('$systemd')"

if [[ "$kernel" != "$eac" ]]; then
  warn "linux-garuda is $kernel, linux-garuda-eac is $eac, waiting for both"
  exit 0
fi

published "garuda-uki/$kernel/garuda-secureboot.crt" || echo "linux-garuda $kernel"
published "systemd-boot-signed/$systemd/garuda-secureboot.crt.sha256" || echo "systemd $systemd"
