#!/usr/bin/env bash
# Usage: ci/openqa-gate.sh <edition> <iso-path>
#   Starts an openQA worker for this job only, schedules the install scenario
#   on OPENQA_HOST for it and waits. Exits 0 only if all jobs passed. See
#   docs/ci.md#openqa.

set -euo pipefail

edition="${1:?usage: ci/openqa-gate.sh <edition> <iso-path>}"
iso_path="${2:?usage: ci/openqa-gate.sh <edition> <iso-path>}"

for var in OPENQA_HOST OPENQA_API_KEY OPENQA_API_SECRET OPENQA_DISTRI_URL OPENQA_DISTRI_REF CI_PIPELINE_ID CI_JOB_ID; do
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

# Without CACHEDIRECTORY the worker takes the ISO from its share directory, so
# the web UI never downloads it
mkdir -p /data/factory/iso
ln -sfn "$iso_path" "/data/factory/iso/$iso"

host="${OPENQA_HOST#*://}"
host="${host%%[:/]*}"
cat >/data/conf/workers.ini <<INI
[global]
HOST = $OPENQA_HOST
WORKER_CLASS = $worker_class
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

# Keep in sync with scenarios.sh of the test repository
scenarios="$(mktemp)"
trap 'rm -f "$scenarios"' EXIT
cat >"$scenarios" <<YAML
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
      UEFI_PFLASH_CODE: /usr/share/garuda-openqa/ovmf-code.bin
      UEFI_PFLASH_VARS: /usr/share/garuda-openqa/ovmf-vars.bin
      QEMUCPUS: '4'
job_templates:
  install:
    product: garuda-$edition
    machine: uefi
    settings:
      GARUDA_SCENARIO: install
      USBBOOT: '1'
      BOOTFROM: c
      HDDSIZEGB: '40'
      QEMURAM: '6144'
YAML

echo "Results: $OPENQA_HOST/tests/overview?distri=garuda&version=$version&build=$build"

status=0

# openqa-cli is Perl and block-buffers into the pipe, so awk would only see the
# job states once the job ended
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
