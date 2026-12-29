#!/usr/bin/env bash
# Build Garuda images with mkosi.
#
# Usage:
#   ./build.sh distrobox [mkosi args]
#   ./build.sh oci [mkosi args]
#   ./build.sh lima [mkosi args]
#   ./build.sh iso <edition> [mkosi args]
#   ./build.sh vm <edition> [mkosi args]
#   ./build.sh nspawn <edition> [mkosi args]
#   ./build.sh uki [mkosi args]
#   ./build.sh recovery [mkosi args]
#   ./build.sh clean old|layers|caches|all [--yes]
#     removes old images, then the layers, then the caches, then the downloads
#     (each level includes the ones before it, shows sizes and asks first)
#   build test iso|vm [edition] | lima | distrobox [test options]
#   build virt iso|vm [edition] [virt options] | list | rm <domain>...|--all
#   build --test[=<opt>,...] | --openqa | --virt[=<opt>,...] <output> ...
#     devshell build only: tests an image as the user, see scripts/build.sh
#
# Extra args go to mkosi as is, for example -E KERNEL=linux-lts.
# Options, before the output name:
#   --refresh-keys     download the chaotic keyring and mirrorlist again
#   --fresh            rebuild every layer and reinstall all packages
#   --rebuild-layer L  rebuild layer L and the layers above it, repeatable
#                      (layers with package updates are rebuilt anyway)
#   --explain          print which layers a build would reuse or rebuild and why,
#                      then stop (syncs the repository databases, builds nothing)
#   --container        build inside the ci/Containerfile builder image
#                      (privileged podman, for hosts without Arch tools such as NixOS)
#   --rebuild-builder  build the builder image again (with --container)
#
# Environment:
#   VERSION          image version as YYYYMMDD, default today
#   ISO_COMPRESSION  fast (lz4, default), balanced (zstd level 3, CI default)
#                    or max (zstd level 19, releases)
#   SB_KEY, SB_CERT  Secure Boot key (PEM file or pkcs11: URI) and PEM cert,
#                    signs the ISO boot chain, the generic UKI and the recovery
#   SB_CA_CERT       PEM cert of the CA that issued SB_CERT, the cert that
#                    machines enroll (optional, default SB_CERT)
#   BUILDER_UPDATE   with --container, when ci/Containerfile changed since the
#                    builder image was built: ask (default, warns without a
#                    terminal), yes (rebuild) or no (do not check)
#   .env.local in the checkout sets defaults for these, see .env.local.example
#
# Needs root (mkosi, loop devices, mounts).

set -euo pipefail

# errtrace passes the trap on to functions and subshells. The trap does not
# exit, so set -e still exits with the status of the failing command.
set -o errtrace
trap 'printf "\033[1;31m==> ERROR:\033[0m %s:%s: %s\n" "${BASH_SOURCE[0]}" "$LINENO" "$BASH_COMMAND" >&2' ERR

cd "$(dirname "$(readlink -f "$0")")"

# shellcheck source=lib/env.sh
source lib/env.sh
load_env_local "$PWD"

readonly SANDBOX="mkosi.sandbox"
readonly OUTPUT_DIR="$PWD/mkosi.output" # absolute, so the paths stay valid in subshells that change directory
VERSION="${VERSION:-$(date +%Y%m%d)}"   # garuda-tools dist_timestamp

# Reproducible builds: all image timestamps are the last commit time.
# safe.directory: root runs git on a checkout owned by the user.
if [[ -z "${SOURCE_DATE_EPOCH:-}" ]]; then
  SOURCE_DATE_EPOCH="$(git -c safe.directory='*' log -1 --format=%ct 2>/dev/null || date -u -d "$VERSION" +%s)"
fi
export SOURCE_DATE_EPOCH
readonly VERSION SOURCE_DATE_EPOCH

# shellcheck source=lib/log.sh
source lib/log.sh

[[ "$VERSION" =~ ^[0-9]{8}$ ]] || die "VERSION must be a date as YYYYMMDD, not $VERSION"

usage() {
  # The header comment must not contain an empty line
  sed -n '2,/^$/p' "$0" | sed -e '/^$/d' -e 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# shellcheck source=lib/args.sh
source lib/args.sh
# shellcheck source=lib/timings.sh
source lib/timings.sh
# shellcheck source=lib/chaotic.sh
source lib/chaotic.sh
# shellcheck source=lib/secureboot.sh
source lib/secureboot.sh
# shellcheck source=lib/layers.sh
source lib/layers.sh
# shellcheck source=lib/disk.sh
source lib/disk.sh
# shellcheck source=lib/lima.sh
source lib/lima.sh
# shellcheck source=lib/vm.sh
source lib/vm.sh
# shellcheck source=lib/iso.sh
source lib/iso.sh
# shellcheck source=lib/uki.sh
source lib/uki.sh
# shellcheck source=lib/recovery.sh
source lib/recovery.sh
# shellcheck source=lib/oci.sh
source lib/oci.sh
# shellcheck source=lib/container.sh
source lib/container.sh
# shellcheck source=lib/clean.sh
source lib/clean.sh

# Post-build steps run in the mkosi tools tree, so they use the same tool
# versions as mkosi itself.
run_post() {
  local profile="$1"
  shift

  log "Post-build steps in the mkosi tools tree"
  timed "post-build steps" mkosi --profile "$profile" sandbox -- env VERSION="$VERSION" ISO_COMPRESSION="$ISO_COMPRESSION" \
    SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" SB_KEY="$SB_KEY" SB_CERT="$SB_CERT" SB_CA_CERT="$SB_CA_CERT" \
    "$PWD/build.sh" --post "$@"
}

# iso-test and vm-test run as the user, mkosi.cache belongs to root
prepare_qemu_dir() {
  mkdir -p mkosi.cache
  install -d -o "$(stat -c %u .)" -g "$(stat -c %g .)" mkosi.cache/qemu
}

post_main() {
  load_stamps
  check_secureboot_certs

  case "$1" in
    distrobox | oci)
      check_presets "$OUTPUT_DIR/base"
      if [[ "$1" == distrobox ]]; then
        timed "post: OCI layers" oci_image distrobox /sbin/init "Garuda Linux distrobox" \
          "Garuda Linux for distrobox, systemd as init with --init. Create it with --pre-init-hooks 'pacman-key --init && pacman-key --populate', the image has no pacman keyring." \
          com.github.containers.toolbox=true
      else
        timed "post: OCI layers" oci_image oci /usr/bin/bash "Garuda Linux" \
          "Garuda Linux base system for podman and docker. Its pacman keyring is made at build time and shared by every container."
      fi
      timed "post: SBOM" write_sbom "$OUTPUT_DIR/garuda-$1.manifest" "garuda-$1"
      ;;
    lima)
      timed "post: Lima disk" post_lima
      timed "post: SBOM" write_sbom "$OUTPUT_DIR/garuda-lima.manifest" garuda-lima
      ;;
    iso)
      # live contains every layer below it, so this covers all presets
      check_presets "$OUTPUT_DIR/live"
      post_iso "$2"
      ;;
    vm)
      timed "post: VM disk" post_vm "$2"
      timed "post: SBOM" write_sbom "$OUTPUT_DIR/garuda-vm.manifest" "garuda-vm-$2"
      ;;
    nspawn)
      mv "$OUTPUT_DIR/garuda-nspawn" "$OUTPUT_DIR/garuda-nspawn-$2"
      mv "$OUTPUT_DIR/garuda-nspawn.manifest" "$OUTPUT_DIR/garuda-nspawn-$2.manifest"
      timed "post: SBOM" write_sbom "$OUTPUT_DIR/garuda-nspawn-$2.manifest" "garuda-nspawn-$2"
      ;;
    uki)
      timed "post: generic UKIs" post_uki
      ;;
    recovery)
      timed "post: recovery UKI and package" post_recovery
      ;;
  esac
}

# The live layer takes the garuda-recovery package through ExtraTrees=, so the
# recovery layer and its package come before the other layers of the ISO.
# Leaves recovery out of REBUILT for the run_mkosi of the ISO.
build_recovery_first() {
  local iso_args=("${MKOSI_ARGS[@]}")

  if [[ -n "${REBUILT[recovery]:-}" ]]; then
    local rest=("${!REBUILT[@]}")
    MKOSI_ARGS=(--profile recovery "$@")
    REBUILT=([recovery]=1)
    run_mkosi
    echo "${NEW_STAMP[recovery]}" >"$STAMPS/recovery"
    echo recovery >"$STAMPS/.rebuilt"
    run_post recovery recovery

    REBUILT=()
    local layer
    for layer in "${rest[@]}"; do
      [[ "$layer" == recovery ]] || REBUILT[$layer]=1
    done
  elif ! compgen -G "$RECOVERY_PKG_DIR/*.pkg.tar.zst" >/dev/null; then
    MKOSI_ARGS=(--profile recovery "$@")
    echo >"$STAMPS/.rebuilt"
    run_post recovery recovery
  fi

  MKOSI_ARGS=("${iso_args[@]}")
}

main() {
  local refresh=false container=false rebuild=false post=false
  local passthrough=()

  while [[ $# -gt 0 && "$1" == --* ]]; do
    case "$1" in
      --refresh-keys)
        refresh=true
        passthrough+=("$1")
        ;;
      --fresh)
        FORCE=(--force --force)
        passthrough+=("$1")
        ;;
      --rebuild-layer)
        [[ -n "${2:-}" && -n "${LAYER_BELOW[$2]+set}" ]] || die "--rebuild-layer needs one of: ${!LAYER_BELOW[*]}"
        FORCED[$2]=1
        passthrough+=("$1" "$2")
        shift
        ;;
      --explain)
        EXPLAIN=true
        passthrough+=("$1")
        ;;
      --container) container=true ;;
      --rebuild-builder) rebuild=true ;;
      --post) post=true ;; # internal, see run_post
      --packages)          # internal, see check_packages
        shift
        packages_main "$@"
        return
        ;;
      --help) usage ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done

  [[ $# -ge 1 ]] || usage 1
  [[ $EUID -eq 0 ]] || die "run as root"

  # Before the container: removing files needs root, not the builder image
  if [[ "$1" == clean ]]; then
    shift
    clean_main "$@"
    return
  fi

  check_secureboot

  if [[ "$post" == true ]]; then
    post_main "$@"
    return
  fi

  if [[ "$container" == true ]]; then
    run_in_container "$rebuild" "${passthrough[@]}" "$@"
  fi

  local output="$1"
  shift

  timings_start
  timed "keyring and mirrorlist" fetch_chaotic "$refresh"
  write_secureboot_tree
  prepare_qemu_dir
  mkdir -p "$LOCAL_PACKAGES"
  normalize_modes

  case "$output" in
    distrobox | oci)
      MKOSI_ARGS=(--profile "$output" "$@")
      prepare_layers "" base -- "$@"
      remove_output "$OUTPUT_DIR/garuda-$output" "$OUTPUT_DIR/garuda-$output-tree"
      run_mkosi
      write_stamps
      run_post "$output" "$output"
      ;;
    lima)
      MKOSI_ARGS=(--profile lima "$@")
      prepare_layers "" base root -- "$@"
      remove_output "$OUTPUT_DIR/garuda-lima" "$OUTPUT_DIR/garuda-lima.raw"
      run_mkosi
      write_stamps
      run_post lima lima
      ;;
    uki)
      MKOSI_ARGS=(--profile uki "$@")
      prepare_layers "" base root -- "$@"
      run_mkosi
      write_stamps
      run_post uki uki
      ;;
    recovery)
      MKOSI_ARGS=(--profile recovery "$@")
      timed "shim download" download_shim
      prepare_layers "" recovery -- "$@"
      run_mkosi
      write_stamps
      run_post recovery recovery
      ;;
    iso | vm | nspawn)
      [[ $# -ge 1 ]] || die "$output needs an edition, for example: ./build.sh $output mokka"
      local edition="$1"
      shift
      # mkosi splits --profile on commas, so "mokka," would build a broken image
      check_edition "$PWD" "$edition"

      local kernel_args=()
      mapfile -t kernel_args < <(edition_args "$edition" "$@")
      MKOSI_ARGS=(--profile "$output" --profile "$edition" "${kernel_args[@]}" "$@")

      if [[ "$output" == iso ]]; then
        timed "shim download" download_shim
        prepare_layers "$edition" recovery base root desktop live drivers live-initrd -- "${kernel_args[@]}" "$@"
        build_recovery_first "$@"
      else
        # The layers up to desktop, shared with the ISO build of the edition
        prepare_layers "$edition" base root desktop -- "${kernel_args[@]}" "$@"
        if [[ "$output" == nspawn ]]; then
          remove_output "$OUTPUT_DIR/garuda-nspawn" "$OUTPUT_DIR/garuda-nspawn-$edition"
        else
          remove_output "$OUTPUT_DIR/garuda-vm" "$OUTPUT_DIR/garuda-vm.raw"
        fi
      fi
      run_mkosi
      write_stamps
      run_post "$output" "$output" "$edition"
      ;;
    *)
      usage 1
      ;;
  esac
}

main "$@"
