# shellcheck shell=bash

readonly ISO_LAYERS=(root desktop drivers live)

declare -rA EDITION_KERNEL=()

ISO_WORK=""

cleanup_iso() {
  if [[ -n "$ISO_WORK" ]]; then
    rm -rf --one-file-system "$ISO_WORK"
  fi
}

# Edition kernel (iso-profiles profile.conf kernel=), unless -E KERNEL= is given.
# Prints the mkosi arguments one per line, for mapfile.
edition_args() {
  local edition="$1" arg
  shift

  [[ -n "${EDITION_KERNEL[$edition]:-}" ]] || return 0

  for arg in "$@"; do
    [[ "$arg" == KERNEL=* || "$arg" == *=KERNEL=* || "$arg" == -EKERNEL=* ]] && return 0
  done

  printf '%s\n' -E "KERNEL=${EDITION_KERNEL[$edition]}"
}

# ISO 9660 volume IDs hold at most 32 characters. The initrd finds the ISO by it.
iso_label() {
  local edition="$1" image_version="$2" label
  label="GARUDA_${edition^^}_$image_version"
  label="${label//-/}"
  echo "${label:0:32}"
}

# Children of a whiteout need no whiteout of their own. Neither do the children
# of a directory that the upper layer replaced with a file or symlink: overlayfs
# hides the lower directory behind it.
under_whiteout() {
  local out="$1" path="$2"
  while [[ "$path" == */* ]]; do
    path="${path%/*}"
    [[ -c "$out/$path" ]] && return 0
    [[ -L "$out/$path" || (-e "$out/$path" && ! -d "$out/$path") ]] && return 0
  done

  return 1
}

# Deleted files become overlayfs whiteouts (char device 0/0). The layers only
# work stacked in overlayfs. --checksum: mkosi clamps every mtime to
# SOURCE_DATE_EPOCH, so size and time cannot tell changed files apart.
make_layer_diff() {
  local lower="$1" upper="$2" out="$3" lists="$ISO_WORK/lists/${3##*/}"

  mkdir -p "$out" "$lists"
  rsync -aHAX --checksum --checksum-choice=xxh3 --compare-dest="$lower/" "$upper/" "$out/"

  (cd "$lower" && find . -mindepth 1 | LC_ALL=C sort) >"$lists/lower"
  (cd "$upper" && find . -mindepth 1 | LC_ALL=C sort) >"$lists/upper"

  local path
  while IFS= read -r path; do
    under_whiteout "$out" "$path" && continue
    mkdir -p "$out/${path%/*}"
    mknod "$out/$path" c 0 0
  done < <(LC_ALL=C comm -23 "$lists/lower" "$lists/upper")
}

# max is slow to build but still fast to read in the live session. balanced
# (zstd level 3) is about 17 % smaller than lz4 for a little more time, levels
# up to 9 gain only 2 % more.
# shellcheck disable=SC2054 # commas belong to the mkfs.erofs options
case "${ISO_COMPRESSION:=fast}" in
  fast) EROFS_OPTS=(-zlz4) ;;
  balanced) EROFS_OPTS=(-zzstd,level=3 -C65536) ;;
  max) EROFS_OPTS=(-zzstd,level=19 -C1048576) ;;
  *) die "ISO_COMPRESSION must be fast, balanced or max, not $ISO_COMPRESSION" ;;
esac

# A UUID derived from a name and SOURCE_DATE_EPOCH, for reproducible images
derived_uuid() {
  local h
  h="$(printf 'garuda-%s-%s' "$1" "$SOURCE_DATE_EPOCH" | sha256sum)"
  echo "${h:0:8}-${h:8:4}-${h:12:4}-${h:16:4}-${h:20:12}"
}

# Fixed times and a derived UUID make the image depend only on its content.
make_erofs() {
  mkfs.erofs --quiet "${EROFS_OPTS[@]}" -T"$SOURCE_DATE_EPOCH" \
    -U"$(derived_uuid "$3")" "$2" "$1"
}

# dm-verity hash tree of a layer image. The initrd opens the layer with the
# root hash from the boot entry, so every block read is checked. Salt and UUID
# are derived, so the hash image depends only on the layer image.
make_verity() {
  local data="$1" hash="$2" roothash="$3" name="$4" salt
  salt="$(printf 'garuda-verity-%s-%s' "$name" "$SOURCE_DATE_EPOCH" | sha256sum | cut -d' ' -f1)"
  rm -f "$hash" "$roothash"
  veritysetup format --data-block-size=4096 --hash-block-size=4096 \
    --salt="$salt" --uuid="$(derived_uuid "verity-$name")" \
    --root-hash-file="$roothash" "$data" "$hash" >/dev/null
}

# Signed builds start shim, which checks systemd-boot against the MOK list.
# Unsigned builds start systemd-boot directly.
install_boot_loader() {
  local tree="$1" esp="$2" sdboot="$1/usr/lib/systemd/boot/efi/systemd-bootx64.efi"
  [[ -f "$sdboot" ]] || die "$sdboot missing in the live layer"

  mkdir -p "$esp/EFI/BOOT" "$esp/EFI/garuda" "$esp/loader/entries"
  if sb_enabled; then
    fetch_shim "$ISO_WORK/shim"
    install -m 0644 "$ISO_WORK/shim/shimx64.efi" "$esp/EFI/BOOT/BOOTX64.EFI"
    install -m 0644 "$ISO_WORK/shim/mmx64.efi" "$esp/EFI/BOOT/mmx64.efi"

    # shim starts grubx64.efi from its own directory
    sb_sign "$sdboot" "$esp/EFI/BOOT/grubx64.efi"
    sb_verify "$esp/EFI/BOOT/grubx64.efi"
    sb_write_der "$esp/EFI/garuda/garuda-secureboot.cer"
  else
    install -m 0644 "$sdboot" "$esp/EFI/BOOT/BOOTX64.EFI"
  fi

  if [[ -f "$tree/boot/memtest86+/memtest86x64.efi" ]]; then
    sb_sign "$tree/boot/memtest86+/memtest86x64.efi" "$esp/EFI/garuda/memtest86x64.efi"
    sb_verify "$esp/EFI/garuda/memtest86x64.efi"
  fi
}

# id|title|options of each UKI profile, profile 0 is the default. checksum=y
# reads the whole medium first and stops on a damaged block.
boot_profiles() {
  local free="driver=free nouveau.modeset=1 i915.modeset=1 radeon.modeset=1"
  local nonfree="driver=nonfree nouveau.modeset=0 i915.modeset=1 radeon.modeset=1"
  local confirm="CONFIRM=The first start with persistence adds a partition to the free space of this USB stick."

  # The last field is an optional CONFIRM= or CONDITION_*= line of the .profile section, see systemd-stub(7)
  printf '%s|%s|%s|%s\n' \
    free "open source drivers" "$free" "" \
    nonfree "proprietary drivers (NVIDIA)" "$nonfree" "" \
    free-copytoram "open source drivers, copied to RAM" "$free copytoram checksum=y" "" \
    nonfree-copytoram "proprietary drivers (NVIDIA), copied to RAM" "$nonfree copytoram checksum=y" "" \
    free-persistence "open source drivers, with persistence" "$free persistence" "$confirm" \
    nonfree-persistence "proprietary drivers (NVIDIA), with persistence" "$nonfree persistence" "$confirm" \
    verify "verify the medium, then boot (open source drivers)" "$free checksum=y" ""
}

# One signature covers kernel, initrd and the verity root hashes on the command
# line, so Secure Boot reaches every block of the layers. No quiet or splash.
build_live_uki() {
  local tree="$1" esp="$2" kver="$3" label="$4" verity="$5" edition="$6" initrd
  local common="garuda.label=$label garuda.verity=$verity rd.systemd.gpt_auto=0 systemd.show_status=1 fbcon=font:TER16x32"

  initrd="$(layer_output live-initrd)"
  [[ -f "$initrd" ]] || die "$initrd not found"
  [[ -d "$OUTPUT_DIR/root/usr/lib/modules/$kver" ]] ||
    die "the live kernel $kver differs from the root layer kernel, and the initrd has the root layer modules"

  local ucode
  for ucode in amd intel; do
    [[ -f "$tree/boot/$ucode-ucode.img" ]] || die "$tree/boot/$ucode-ucode.img missing, the UKI loads it"
  done

  local work="$ISO_WORK/uki" stubs="$tree/usr/lib/systemd/boot/efi"
  mkdir -p "$work" "$esp/EFI/Linux"
  sed "s/^PRETTY_NAME=.*/PRETTY_NAME=\"Garuda Linux $edition\"/" "$tree/usr/lib/os-release" >"$work/os-release"

  # Editions share live-initrd, so the bootvine colors of the edition come as an extra initrd
  local file colors=() color_args=()
  for file in etc/bootvine.toml etc/kmscon/bootvine.toml; do
    if [[ -f "$tree/$file" ]]; then
      colors+=("$file type=file mode=0644 contents=$tree/$file")
    fi
  done
  if ((${#colors[@]} > 0)); then
    printf '%s\n' '#mtree' "/set uid=0 gid=0 time=$SOURCE_DATE_EPOCH" 'etc type=dir mode=0755' \
      'etc/kmscon type=dir mode=0755' "${colors[@]}" |
      bsdtar --format=newc -cf "$work/colors.cpio" @-
    color_args=(--initrd="$work/colors.cpio")
  fi

  log "Building the boot UKI"
  local n=0 id title args key joins=()
  while IFS='|' read -r id title args key; do
    printf 'ID=%s\nTITLE=%s\n%s\n' "$id" "$title" "$key" >"$work/$n.profile"
    echo "$common $args" >"$work/$n.cmdline"
    if ((n > 0)); then
      ukify build --stub="$stubs/addonx64.efi.stub" --profile="@$work/$n.profile" \
        --cmdline="@$work/$n.cmdline" --output="$work/$n.efi" >/dev/null
      joins+=("--join-profile=$work/$n.efi")
    fi
    n=$((n + 1))
  done < <(boot_profiles)

  local sign_args=()
  mapfile -t sign_args < <(sb_ukify_args)
  ukify build --stub="$stubs/linuxx64.efi.stub" --linux="$tree/usr/lib/modules/$kver/vmlinuz" \
    --initrd="$tree/boot/amd-ucode.img" --initrd="$tree/boot/intel-ucode.img" \
    --initrd="$initrd" "${color_args[@]}" \
    --uname="$kver" --os-release="@$work/os-release" \
    --profile="@$work/0.profile" --cmdline="@$work/0.cmdline" "${joins[@]}" \
    "${sign_args[@]}" --output="$esp/EFI/Linux/garuda.efi" >/dev/null
  sb_verify "$esp/EFI/Linux/garuda.efi"
}

# The UKI in EFI/Linux needs no entry file. openQA needs the editor.
write_boot_menu() {
  local esp="$1"

  log "Writing the systemd-boot menu"
  cat >"$esp/loader/loader.conf" <<CONF
timeout 10
default garuda.efi
editor yes
auto-firmware yes
auto-poweroff yes
auto-reboot yes
console-mode keep
CONF

  if [[ -f "$esp/EFI/garuda/memtest86x64.efi" ]]; then
    printf 'title    Memory test (memtest86+)\nsort-key zz-memtest\nefi      /EFI/garuda/memtest86x64.efi\n' \
      >"$esp/loader/entries/memtest.conf"
  fi
}

# The ESP is a GPT partition, which the El Torito boot catalog also points to.
# --invariant, -i and mcopy -m fix volume ID and file times for reproducibility.
make_efi_image() {
  local esp="$1" efi_img="$ISO_WORK/efiboot.img" efi_kib
  # FAT needs room for its tables and directories on top of the files
  efi_kib=$(($(du -sk --apparent-size "$esp" | cut -f1) * 105 / 100 + 8192))

  local mkfs_args=(
    --invariant
    -i "$(printf '%08X' $((SOURCE_DATE_EPOCH & 0xFFFFFFFF)))"
    -C
    -n GARUDA_EFI
  )

  rm -f "$efi_img"
  mkfs.fat "${mkfs_args[@]}" "$efi_img" "$efi_kib" >/dev/null

  find "$esp" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
  mcopy -s -m -i "$efi_img" "$esp"/* ::/
}

build_live_boot() {
  local tree="$1" kver="$2" label="$3" verity="$4" edition="$5"

  local esp="$ISO_WORK/esp"
  install_boot_loader "$tree" "$esp"
  build_live_uki "$tree" "$esp" "$kver" "$label" "$verity" "$edition"
  write_boot_menu "$esp"
  make_efi_image "$esp"
}

# repo-add stamps the build time on the archive entries, the repack makes them reproducible
repack_repo_db() {
  local archive="$1" tmp
  tmp="$(mktemp -d -p "$ISO_WORK")"
  bsdtar -xf "$archive" -C "$tmp"
  find "$tmp" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
  (cd "$tmp" && find . -mindepth 1 -printf '%P\n' | LC_ALL=C sort |
    bsdtar --format=ustar --uid 0 --gid 0 --numeric-owner --no-recursion -cf - -T -) |
    gzip -9 -n >"$archive"
  rm -rf "$tmp"
}

# /opt/ght alone, without the packages that the desktop of this edition has installed
make_drivers_tree() {
  local out="$1" tree="$OUTPUT_DIR/drivers" repo file name extra packages=()
  local -A installed=()
  repo="$out/opt/ght/pkg"

  extra="$(LC_ALL=C comm -3 \
    <(cd "$OUTPUT_DIR/root" && find . -mindepth 1 | LC_ALL=C sort) \
    <(cd "$tree" && find . -mindepth 1 -path ./opt/ght -prune -o -print | LC_ALL=C sort))"
  [[ -z "$extra" ]] ||
    die "the drivers layer differs from root outside /opt/ght: $(head -n 5 <<<"$extra" | tr -s '\t\n' ' ')"

  for file in "$OUTPUT_DIR"/desktop/var/lib/pacman/local/*/desc; do
    [[ -f "$file" ]] || continue
    name="${file%/desc}"
    name="${name##*/}"
    installed[${name%-*-*}]=1
  done
  ((${#installed[@]} > 0)) || die "no package database in the desktop layer"

  mkdir -p "$repo"
  chmod --reference="$tree/opt" "$out/opt"
  rsync -aHAX --exclude='/pkg/*' "$tree/opt/ght/" "$out/opt/ght/"

  for file in "$tree"/opt/ght/pkg/*.pkg.tar*; do
    [[ -f "$file" && "$file" != *.sig ]] || continue

    read -r name _ < <(local_package_id "$file")
    [[ -n "${installed[$name]:-}" ]] && continue

    cp -a --reflink=auto "$file" "$repo/"
    if [[ -f "$file.sig" ]]; then
      cp -a --reflink=auto "$file.sig" "$repo/"
    fi

    packages+=("$repo/${file##*/}")
  done
  ((${#packages[@]} > 0)) || die "no driver packages in $tree/opt/ght/pkg"

  repo-add --quiet "$repo/ght.db.tar.gz" "${packages[@]}" >/dev/null
  repack_repo_db "$repo/ght.db.tar.gz"
  repack_repo_db "$repo/ght.files.tar.gz"
}

# A background job of make_layer_images
make_layer_image() {
  local layer="$1" cache="$2" key="$3" start=$SECONDS

  rm -f "$cache/$layer.key" "$cache/$layer.erofs"
  if [[ "$layer" == root ]]; then
    make_erofs "$OUTPUT_DIR/root" "$cache/root.erofs" root
  elif [[ "$layer" == drivers ]]; then
    make_drivers_tree "$ISO_WORK/drivers.tree"
    make_erofs "$ISO_WORK/drivers.tree" "$cache/drivers.erofs" drivers
    rm -rf --one-file-system "$ISO_WORK/drivers.tree"
  else
    make_layer_diff "$OUTPUT_DIR/${LAYER_BELOW[$layer]}" "$OUTPUT_DIR/$layer" "$ISO_WORK/$layer.diff"
    make_erofs "$ISO_WORK/$layer.diff" "$cache/$layer.erofs" "$layer"
    rm -rf --one-file-system "$ISO_WORK/$layer.diff"
  fi

  make_verity "$cache/$layer.erofs" "$cache/$layer.verity" "$cache/$layer.roothash" "$layer"
  echo "$key" >"$cache/$layer.key"
  echo "$((SECONDS - start))" >"$ISO_WORK/$layer.seconds"
}

# Cached per layer stamp and erofs options. drivers.erofs also depends on the desktop.
make_layer_images() {
  local layer_dir="$1" cache="$OUTPUT_DIR/.erofs" layer key rebuilt failed=()
  local -A pid=()

  log "Making the layer images"
  mkdir -p "$layer_dir" "$cache"

  for layer in "${ISO_LAYERS[@]}"; do
    key="${NEW_STAMP[$layer]}"
    rebuilt="${REBUILT[$layer]:-}"
    if [[ "$layer" == drivers ]]; then
      key+=" ${NEW_STAMP[desktop]}"
      rebuilt+="${REBUILT[desktop]:-}"
    fi

    key="$(printf '%s\n' "$key" "${EROFS_OPTS[*]}" | sha256sum | cut -d' ' -f1)"

    if [[ -z "$rebuilt" && -f "$cache/$layer.erofs" &&
      -f "$cache/$layer.verity" && -f "$cache/$layer.roothash" &&
      "$(cat "$cache/$layer.key" 2>/dev/null)" == "$key" ]]; then
      log "Reusing $layer.erofs"
    else
      make_layer_image "$layer" "$cache" "$key" &
      pid[$layer]=$!
    fi
  done

  for layer in "${!pid[@]}"; do
    wait "${pid[$layer]}" || failed+=("$layer")
  done
  ((${#failed[@]} == 0)) || die "could not make the layer images: ${failed[*]}"

  for layer in "${ISO_LAYERS[@]}"; do
    if [[ -n "${pid[$layer]:-}" ]]; then
      timing_add "post: erofs $layer (${ISO_COMPRESSION})" "$(cat "$ISO_WORK/$layer.seconds")"
    fi

    cp --reflink=auto "$cache/$layer.erofs" "$layer_dir/$layer.erofs"
    cp --reflink=auto "$cache/$layer.verity" "$layer_dir/$layer.verity"
    cp "$cache/$layer.roothash" "$layer_dir/$layer.roothash"
  done
}

# garuda.verity= of the boot entries: <layer>:<root hash>,...
verity_arg() {
  local layer_dir="$1" layer arg=""
  for layer in "${ISO_LAYERS[@]}"; do
    arg="${arg:+$arg,}$layer:$(tr -d '[:space:]' <"$layer_dir/$layer.roothash")"
  done
  echo "$arg"
}

# The repart.d definitions of the ISO: the ESP, then each layer and its hash
# tree as partitions, found by the initrd by their names.
#
# The types follow the Discoverable Partitions Specification, so that
# systemd-dissect accepts the image. systemd-loop@.service runs it before it
# attaches a CD drive, see garuda-live-mount. The root layer is the root
# partition with its hash tree, both read-only (bit 60). The other layers are
# linux-generic with the no-auto flag (bit 63), which dissect skips: without
# it, eight generic partitions are eight root candidates and dissect refuses
# the image. NoAuto= of repart is ignored for linux-generic, so Flags= sets the
# bit. The live command line has rd.systemd.gpt_auto=0, so nothing mounts the
# root partition on its own.
write_repart_definitions() {
  local dir="$1" n=10 layer

  mkdir -p "$dir"
  printf '[Partition]\nType=esp\nCopyBlocks=/efiboot.img\n' >"$dir/00-esp.conf"

  for layer in "${ISO_LAYERS[@]}"; do
    if [[ "$layer" == root ]]; then
      printf '[Partition]\nType=root\nLabel=garuda-root\nReadOnly=yes\nGrowFileSystem=no\nCopyBlocks=/root.erofs\n' \
        >"$dir/$n-root.conf"
      printf '[Partition]\nType=root-verity\nLabel=garuda-root-verity\nReadOnly=yes\nCopyBlocks=/root.verity\n' \
        >"$dir/$((n + 1))-root-verity.conf"
    else
      printf '[Partition]\nType=linux-generic\nLabel=garuda-%s\nFlags=0x8000000000000000\nCopyBlocks=/%s.erofs\n' \
        "$layer" "$layer" >"$dir/$n-$layer.conf"
      printf '[Partition]\nType=linux-generic\nLabel=garuda-%s-verity\nFlags=0x8000000000000000\nCopyBlocks=/%s.verity\n' \
        "$layer" "$layer" >"$dir/$((n + 1))-$layer-verity.conf"
    fi
    n=$((n + 10))
  done
}

# UEFI only: a GPT disk image, which systemd-repart also makes a valid ISO 9660
# image whose El Torito boot catalog points to the ESP. systemd-boot has no BIOS
# support. The seed makes the partition and disk UUIDs reproducible.
write_iso() {
  local iso="$1" layer_dir="$2" label="$3"

  log "Writing $iso"
  cp --reflink=auto "$ISO_WORK/efiboot.img" "$layer_dir/efiboot.img"
  write_repart_definitions "$ISO_WORK/repart.d"

  rm -f "$iso"
  touch "$iso"
  systemd-repart --no-pager --offline=yes --dry-run=no --empty=allow --size=auto \
    --seed="$(derived_uuid "iso-$label")" \
    --root="$layer_dir" --definitions="$ISO_WORK/repart.d" \
    --el-torito=yes --el-torito-volume="$label" --el-torito-publisher="Garuda Linux" \
    "$iso" >"$ISO_WORK/repart.log" 2>&1 ||
    die "systemd-repart failed: $(tail -n 20 "$ISO_WORK/repart.log")"

  # VirtualBox takes only whole 2048-byte sectors. The backup GPT then moves to
  # the new end.
  local size
  size="$(stat -c %s "$iso")"
  if ((size % 2048)); then
    truncate --size=$(((size + 2047) / 2048 * 2048)) "$iso"
    sfdisk --quiet --relocate gpt-bak-std "$iso"
  fi

  # A broken write must not look like a successful build
  local need=0 f
  size="$(stat -c %s "$iso")"
  for f in "$layer_dir"/*.erofs "$layer_dir"/*.verity; do
    need=$((need + $(stat -c %s "$f")))
  done
  ((size > need)) || die "$iso is smaller than its layers"
}

# Only the newest ISO of an edition and kernel stays: one is 5 to 6 GB. The
# kernel in the pattern keeps dr460nized from matching dr460nized-gaming.
prune_isos() {
  local iso="$1" edition="$2" kernel="$3" old

  for old in "$OUTPUT_DIR/garuda-$edition-$kernel-"[0-9]*.iso; do
    [[ -e "$old" && "$old" != "$iso" ]] || continue
    log "Removing the older ${old##*/}"
    rm -f "$old" "$old.manifest" "$old.sha256" "$old.spdx.json"
  done
}

finish_iso() {
  local iso="$1" edition="$2" kernel="$3"

  prune_isos "$iso" "$edition" "$kernel"
  (cd "$OUTPUT_DIR" && sha256sum "${iso##*/}" >"${iso##*/}.sha256")

  install -m 0644 "$OUTPUT_DIR/live.manifest" "$iso.manifest"
  # Unversioned name, for comparing with the last build
  install -m 0644 "$OUTPUT_DIR/live.manifest" "$OUTPUT_DIR/garuda-$edition.iso.manifest"
  write_sbom "$iso.manifest" "garuda-$edition"
  install -m 0644 "$iso.spdx.json" "$OUTPUT_DIR/garuda-$edition.iso.spdx.json"

  ln -sf "${iso##*/}" "$OUTPUT_DIR/garuda-$edition.iso"
}

post_iso() {
  local edition="$1" layer

  for layer in "${ISO_LAYERS[@]}"; do
    [[ -d "$OUTPUT_DIR/$layer" ]] || die "$OUTPUT_DIR/$layer not found"
  done

  local live="$OUTPUT_DIR/live" info kver kernel
  info="$(tree_kernel "$live")"
  kver="${info%%$'\n'*}" kernel="${info#*$'\n'}"

  ISO_WORK="$OUTPUT_DIR/iso-work"
  cleanup_iso
  mkdir -p "$ISO_WORK"
  trap cleanup_iso EXIT

  local iso="$OUTPUT_DIR/garuda-$edition-$kernel-$VERSION.iso" label
  label="$(iso_label "$edition" "$VERSION")"

  local layer_dir="$ISO_WORK/parts"

  # The layer images first: the boot entries carry their verity root hashes
  make_layer_images "$layer_dir"
  timed "post: live boot" build_live_boot "$live" "$kver" "$label" "$(verity_arg "$layer_dir")" "$edition"
  timed "post: ISO" write_iso "$iso" "$layer_dir" "$label"
  timed "post: checksum and SBOM" finish_iso "$iso" "$edition" "$kernel"

  trap - EXIT
  cleanup_iso
  ISO_WORK=""

  log "Done: $iso"
}
