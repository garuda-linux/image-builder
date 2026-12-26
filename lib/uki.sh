# shellcheck shell=bash
# Signed UKI of the root layer: generic, or EAC for KERNEL=linux-garuda-eac.
# No root=: gpt-auto finds it by partition type, so one signed command line fits every install.

# gpt-auto opens a LUKS root as /dev/mapper/root, so /etc/crypttab must not
# open it again. The root device waits for the passphrase without the 90 s
# device timeout. The kernel of the UKI rarely matches the modules of the
# root, so vfat for /efi is loaded from the initramfs.
readonly UKI_CMDLINE_COMMON="rw rootflags=subvol=@,x-systemd.device-timeout=0 luks.crypttab=no rd.modules_load=vfat"

# Epic requires lockdown and no kexec. lsm= keeps the BPF LSM of linux-garuda-eac.
readonly UKI_CMDLINE_EAC="lockdown=integrity module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1 intel_iommu=on iommu.passthrough=0 lsm=landlock,lockdown,yama,integrity,bpf"

readonly UKI_PROFILE_EAC="CONDITION_SECUREBOOT=yes
CONDITION_TPM=yes"

# systemd-boot sorts EFI/Linux by IMAGE_ID. With the one of the installed kernels,
# the EAC UKI can come first and be the default.
readonly UKI_IMAGE_ID_EAC="garuda-eac"

# ukify_signed <uki> <ukify build args>...: signed when SB_KEY is set, with a
# <uki>.sha256 next to it
ukify_signed() {
  local uki="$1" sign_args=()
  shift
  mapfile -t sign_args < <(sb_ukify_args)

  log "Building ${uki##*/}"
  ukify build "$@" "${sign_args[@]}" --output="$uki" >/dev/null
  sb_verify "$uki"

  (cd "${uki%/*}" && sha256sum "${uki##*/}" >"${uki##*/}.sha256")
}

build_generic_uki() {
  local tree="$1" kver="$2" kernel="$3" work="$4" uki="$5" title="$6" cmdline="$7"
  shift 7
  local initrd="$tree/boot/initramfs-$kernel-fallback.img"
  [[ -f "$initrd" ]] || die "$initrd not found, dracut-install-garuda builds it in the root layer"

  # Its own title in the boot menu
  sed "s/^PRETTY_NAME=\"\(.*\)\"$/PRETTY_NAME=\"\1 ($title)\"/" "$tree/usr/lib/os-release" >"$work/os-release"
  [[ "$kernel" != *-eac ]] || sed -i "s/^IMAGE_ID=.*/IMAGE_ID=$UKI_IMAGE_ID_EAC/" "$work/os-release"
  echo "$cmdline" >"$work/cmdline"

  # The initramfs of dracut has the microcode already
  ukify_signed "$uki" --stub="$tree/usr/lib/systemd/boot/efi/linuxx64.efi.stub" \
    --linux="$tree/usr/lib/modules/$kver/vmlinuz" --initrd="$initrd" \
    --uname="$kver" --os-release="@$work/os-release" --cmdline="@$work/cmdline" "$@"
}

post_uki() {
  local tree="$OUTPUT_DIR/root" info kver kernel
  info="$(tree_kernel "$tree")"
  kver="${info%%$'\n'*}" kernel="${info#*$'\n'}"

  local work="$OUTPUT_DIR/uki-work"
  remove_output "$work"
  mkdir -p "$work"

  local uki="$OUTPUT_DIR/garuda-$kernel-$VERSION.efi"
  if [[ "$kernel" == *-eac ]]; then
    build_generic_uki "$tree" "$kver" "$kernel" "$work" "$uki" "Easy Anti-Cheat" "$UKI_CMDLINE_COMMON $UKI_CMDLINE_EAC" \
      --profile="$UKI_PROFILE_EAC"
  else
    build_generic_uki "$tree" "$kver" "$kernel" "$work" "$uki" "generic" "$UKI_CMDLINE_COMMON"
    sign_systemd_boot "$tree"
  fi
  remove_output "$work"

  # The digit keeps garuda-linux-garuda-eac-* out of the glob of linux-garuda
  local old
  for old in "$OUTPUT_DIR/garuda-$kernel-"[0-9]*.efi; do
    [[ -e "$old" && "$old" != "$uki" ]] || continue
    log "Removing the older ${old##*/}"
    rm -f "$old" "$old.sha256"
  done

  ln -sf "${uki##*/}" "$OUTPUT_DIR/garuda-$kernel.efi"

  log "Done: $uki"
}

sign_systemd_boot() {
  local signed="$OUTPUT_DIR/systemd-bootx64.efi.signed"
  log "Signing systemd-boot"
  sb_sign "$1/usr/lib/systemd/boot/efi/systemd-bootx64.efi" "$signed"
  sb_verify "$signed"
  (cd "$OUTPUT_DIR" && sha256sum "${signed##*/}" >"${signed##*/}.sha256")
}
