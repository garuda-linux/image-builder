# shellcheck shell=bash
# The recovery UKI of installs and its garuda-recovery package, from the
# recovery layer, see docs/recovery.md. The whole tree is the initrd.

# No gpt-auto: it would ask for the LUKS passphrase of an auto-discovered root
# before the menu does. SYSTEMD_SULOGIN_FORCE: emergency.target without a root
# password, for when the menu fails. vt.default_*: the colors of the menu for
# the passphrase prompt, which runs before kmscon.
readonly RECOVERY_CMDLINE="quiet rd.systemd.gpt_auto=0 SYSTEMD_SULOGIN_FORCE=1 \
vt.default_red=30,243,166,249,137,245,148,186,88,243,166,249,137,245,148,166 \
vt.default_grn=30,139,227,226,180,194,226,194,91,139,227,226,180,194,226,173 \
vt.default_blu=46,168,161,175,250,231,213,222,112,168,161,175,250,231,213,200"

# Dot directories: CI removes the garuda-* outputs at the start of every job,
# and the ISO jobs reuse the package of a reused recovery layer
readonly RECOVERY_PKG_DIR="$OUTPUT_DIR/.recovery-package"
readonly RECOVERY_SHIM_DIR="$OUTPUT_DIR/.recovery-shim"

# The package database is for the package check of build.sh, the kernel goes
# into the UKI on its own. mkosi set the mtimes to SOURCE_DATE_EPOCH.
make_recovery_initrd() {
  local tree="$1" kver="$2" out="$3"
  (
    cd "$tree" || exit
    find . \( -path ./var/lib/pacman -o -path "./usr/lib/modules/$kver/vmlinuz" \) -prune -o -print |
      LC_ALL=C sort | cpio --quiet --reproducible -o -H newc
  ) | zstd -q -19 -T0 >"$out"
}

# makepkg refuses root, so it runs as nobody in a directory of its own
build_recovery_package() {
  local uki="$1" work="$2" dir="$2/pkg" out="$2/out"

  mkdir -p "$dir" "$out"
  install -m 0644 mkosi.images/recovery/package/PKGBUILD mkosi.images/recovery/package/*.hook "$dir/"
  install -m 0755 mkosi.images/recovery/package/garuda-recovery-link "$dir/"
  install -m 0644 "$uki" "$dir/garuda-recovery-$VERSION.efi"

  if sb_enabled; then
    fetch_shim "$RECOVERY_SHIM_DIR"
    install -m 0644 "$RECOVERY_SHIM_DIR"/{shimx64,mmx64}.efi "$dir/"
    install -m 0644 "$(sb_enroll_cert)" "$dir/garuda-secureboot.crt"
  fi

  log "Packing garuda-recovery $VERSION"
  chown -R nobody:nobody "$work"
  (
    cd "$dir" || exit
    setpriv --reuid=nobody --regid=nobody --clear-groups \
      env HOME="$work" GARUDA_RECOVERY_VERSION="$VERSION" PKGDEST="$out" SRCDEST="$dir" \
      BUILDDIR="$work/build" SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" \
      makepkg --nodeps --noconfirm --noprogressbar >/dev/null
  )

  remove_output "$RECOVERY_PKG_DIR"
  mkdir -p "$RECOVERY_PKG_DIR"
  install -m 0644 "$out"/garuda-recovery-"$VERSION"-*.pkg.tar.zst "$RECOVERY_PKG_DIR/"
}

post_recovery() {
  local tree="$OUTPUT_DIR/recovery" info kver
  info="$(tree_kernel "$tree")"
  kver="${info%%$'\n'*}"

  local work="$OUTPUT_DIR/recovery-work" uki="$OUTPUT_DIR/garuda-recovery-$VERSION.efi"
  remove_output "$work" "$RECOVERY_SHIM_DIR"
  mkdir -p "$work"

  make_recovery_initrd "$tree" "$kver" "$work/initrd.cpio.zst"
  echo "$RECOVERY_CMDLINE" >"$work/cmdline"
  # The stub of the tools tree: the recovery tree has no systemd-boot
  ukify_signed "$uki" --linux="$tree/usr/lib/modules/$kver/vmlinuz" --initrd="$work/initrd.cpio.zst" \
    --uname="$kver" --os-release="@$tree/usr/lib/os-release" --cmdline="@$work/cmdline"

  build_recovery_package "$uki" "$work"
  remove_output "$work"

  local old
  for old in "$OUTPUT_DIR/garuda-recovery-"[0-9]*.efi; do
    [[ -e "$old" && "$old" != "$uki" ]] || continue
    log "Removing the older ${old##*/}"
    rm -f "$old" "$old.sha256"
  done
  ln -sf "${uki##*/}" "$OUTPUT_DIR/garuda-recovery.efi"

  log "Done: $uki and $(echo "$RECOVERY_PKG_DIR"/*.pkg.tar.zst)"
}
