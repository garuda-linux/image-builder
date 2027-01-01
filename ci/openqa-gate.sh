#!/usr/bin/env bash
# Usage: ci/openqa-gate.sh <edition> <iso-path> [<scenario>]
#   Joins the Tailnet, starts an openQA worker for this job only, schedules
#   the scenario (default install) on OPENQA_HOST for it and waits. Exits 0
#   only if all jobs passed. See docs/ci.md#openqa.

set -euo pipefail

usage="usage: ci/openqa-gate.sh <edition> <iso-path> [<scenario>]"
edition="${1:?$usage}"
iso_path="${2:?$usage}"
scenario="${3:-install}"

for var in OPENQA_HOST OPENQA_API_KEY OPENQA_API_SECRET OPENQA_DISTRI_URL OPENQA_DISTRI_REF OPENQA_TS_AUTHKEY CI_PIPELINE_ID CI_JOB_ID; do
  eval "value=\${$var:-}"
  [ -n "$value" ] || {
    echo "$var is not set, see docs/ci.md" >&2
    exit 1
  }
done
[ -f "$iso_path" ] || {
  echo "No ISO at $iso_path" >&2
  exit 1
}

build="$CI_PIPELINE_ID"
version=image-builder
iso="garuda-$edition-$build.iso"

# Only this job's worker has the class, so no other worker takes the test
worker_class="garuda-ci-$CI_JOB_ID"
worker_log="$PWD/openqa-worker.log"

ts_socket=/run/tailscale/tailscaled.sock
distri="$(mktemp -d)"
trap 'rm -rf "${scenarios:-}" "$distri" "${iso_file_disk:-}"; [ ! -S "$ts_socket" ] || tailscale --socket="$ts_socket" logout || echo "Tailscale logout failed, the node stays in the Tailnet" >&2' EXIT

# The QEMU settings of the scenario, and the scripts it needs before the VM
# starts, come from the tested version of the test repository
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$OPENQA_DISTRI_REF" "$OPENQA_DISTRI_URL" "$distri"

# shellcheck source=/dev/null
. "$distri/scenarios.sh"
mapfile -t settings < <(scenario_vars "$scenario") || true
((${#settings[@]})) || {
  echo "unknown scenario $scenario, see scenarios.sh of the test repository" >&2
  exit 1
}
has_setting() { grep -qx "$1" < <(printf '%s\n' "${settings[@]}"); }

if has_setting QEMU_VIDEO_DEVICE=virtio-vga-gl && ! compgen -G '/dev/dri/renderD*' >/dev/null; then
  echo "No GPU render node in the job container, $scenario runs without virgl" >&2
  mapfile -t settings < <(printf '%s\n' "${settings[@]}" | grep -vx QEMU_VIDEO_DEVICE=virtio-vga-gl)
fi

# CI signs only with the SB_* variables. Exit 77 is allowed to fail: the job warns and publish still runs
if has_setting GARUDA_SECUREBOOT=1; then
  esp_start="$(sfdisk -d "$iso_path" | awk '/^[^ ]+1 :/ { sub(/.*start= */, ""); sub(/,.*/, ""); print }')"
  mdir -i "$iso_path@@$((esp_start * 512))" ::/EFI/garuda/garuda-secureboot.cer >/dev/null 2>&1 || {
    echo "The ISO is unsigned (no EFI/garuda/garuda-secureboot.cer), Secure Boot is not tested" >&2
    exit 77
  }
fi

# Without CACHEDIRECTORY the worker takes the ISO from its share directory, so
# the web UI never downloads it
mkdir -p /data/factory/iso
if has_setting GARUDA_ISO_FILE=1; then
  iso="garuda-$edition-$build-iso-file.img"
  iso_file_disk="/data/factory/iso/$iso"
  "$distri/scripts/iso-file-disk.sh" "$iso_path" "$iso_file_disk"
else
  ln -sfn "$iso_path" "/data/factory/iso/$iso"
fi

# The web UI connects back to the command server of the worker for the live
# view and developer mode, and the job container is only reachable over the
# Tailnet. Userspace networking needs no TUN device and hands incoming
# connections to localhost. With in-memory state the node is ephemeral.
mkdir -p /run/tailscale
tailscaled --tun=userspace-networking --state=mem: --socket="$ts_socket" >"$PWD/tailscaled.log" 2>&1 &
tailscale --socket="$ts_socket" up --auth-key="$OPENQA_TS_AUTHKEY" --hostname="openqa-ci-$CI_JOB_ID" --timeout=60s
worker_ip="$(tailscale --socket="$ts_socket" ip -4)"

host="${OPENQA_HOST#*://}"
host="${host%%[:/]*}"
cat >/data/conf/workers.ini <<INI
[global]
HOST = $OPENQA_HOST
WORKER_CLASS = $worker_class
WORKER_HOSTNAME = $worker_ip
TERMINATE_AFTER_JOBS_DONE = 1
INI
(
  umask 077
  cat >/data/conf/client.conf <<INI
[$host]
key = $OPENQA_API_KEY
secret = $OPENQA_API_SECRET
INI
)

# As root: su of the image's entrypoint fails with "cannot set groups" on the
# build host, and without setgroups the worker user lacks the kvm group
mkdir -p /var/lib/openqa/pool/1
/usr/share/openqa/script/worker --verbose --instance 1 >"$worker_log" 2>&1 &

worker=$!
for _ in $(seq 60); do
  grep -q 'Registered and connected' "$worker_log" && break
  kill -0 "$worker" 2>/dev/null || break
  sleep 2
done

grep -q 'Registered and connected' "$worker_log" || {
  echo "The openQA worker did not register with $OPENQA_HOST:" >&2
  tail -n 30 "$worker_log" >&2
  exit 1
}

# The scenario overrides the firmware (secureboot), so it is a job setting
declare -A job_settings=(
  [UEFI_PFLASH_CODE]=/usr/share/garuda-openqa/ovmf-code.bin
  [UEFI_PFLASH_VARS]=/usr/share/garuda-openqa/ovmf-vars.bin
  [QEMUVGA]=virtio
  # The server refuses the video of a long run (413), which fails the job
  [NOVIDEO]=1
)
for setting in "${settings[@]}"; do
  job_settings[${setting%%=*}]="${setting#*=}"
done

job_settings[IMAGE_BUILDER_COMMIT]="${CI_COMMIT_SHA:-}"
job_settings[IMAGE_BUILDER_REF]="${CI_COMMIT_REF_NAME:-}"
job_settings[ISO_FILE]="$(basename "$(readlink -f "$iso_path")")"
manifest="$(dirname "$iso_path")/garuda-$edition.iso.manifest"
if [ -f "$manifest" ]; then
  job_settings[ISO_VERSION]="$(jq -r '.config.version' "$manifest")"
  job_settings[MKOSI_RELEASE]="$(jq -r '.config.release' "$manifest")"
  while read -r name pkgver; do
    key="${name^^}"
    job_settings[PKG_${key//-/_}]="$pkgver"
  done < <(jq -r '.packages[] | select(.name | IN("linux-garuda", "systemd", "mesa", "calamares-garuda", "kpmcore",
    "bootvine", "garuda-dracut-support", "garuda-systemd-boot", "snapper-tools", "garuda-secureboot-sdboot"))
    | "\(.name) \(.version)"' "$manifest")
fi

scenarios="$(mktemp)"
{
  cat <<YAML
products:
  garuda-$edition:
    distri: garuda
    flavor: $edition
    arch: x86_64
    version: $version
machines:
  uefi:
    backend: qemu
    settings:
      WORKER_CLASS: $worker_class
      UEFI: '1'
      QEMUCPUS: '4'
job_templates:
  $scenario:
    product: garuda-$edition
    machine: uefi
    settings:
YAML
  for key in "${!job_settings[@]}"; do
    printf "      %s: '%s'\n" "$key" "${job_settings[$key]}"
  done
} >"$scenarios"
cat "$scenarios"

echo "Results: $OPENQA_HOST/tests/overview?distri=garuda&version=$version&build=$build"

status=0

# openqa-cli is Perl and block-buffers into the pipe, so awk would only see the
# job states once the job ended
OPENQA_CLI_RETRIES=20 OPENQA_CLI_RETRY_SLEEP_TIME_S=15 \
  PERL5OPT='-MIO::Handle;STDOUT->autoflush(1)' openqa-cli schedule --host "$OPENQA_HOST" \
  --apikey "$OPENQA_API_KEY" --apisecret "$OPENQA_API_SECRET" \
  --monitor --poll-interval 30 \
  --param-file SCENARIO_DEFINITIONS_YAML="$scenarios" \
  DISTRI=garuda VERSION="$version" FLAVOR="$edition" ARCH=x86_64 BUILD="$build" \
  EDITION="$edition" ISO="$iso" \
  CASEDIR="$OPENQA_DISTRI_URL#$OPENQA_DISTRI_REF" PRODUCTDIR=. NEEDLES_DIR='%%CASEDIR%%/needles' \
  __PIPELINE_URL="${CI_PIPELINE_URL:-}" |
  awk '
    /^\{"blocked_by_id"/ { if ($0 == json) next; json = $0 }
    /^Job state of job ID/ { sub(/, waiting.*/, ""); if ($0 == state) next; state = $0 }
    { print; fflush() }
  ' || status=$?

# The job is done before the worker has uploaded the last screenshots. The
# worker exits after the uploads (TERMINATE_AFTER_JOBS_DONE), the end of the CI
# job would kill it before.
for _ in $(seq 150); do
  kill -0 "$worker" 2>/dev/null || break
  sleep 2
done

exit "$status"
