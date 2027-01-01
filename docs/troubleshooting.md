# Troubleshooting

## Build

### Package updates do not arrive

- Cause: the mirror lacks the update, so the layer was reused. See [Building#Package updates](building.md#package-updates).
- Check: look for `Rebuilding the <layer> layer` in the build log, and the version in the manifest:

```console
$ jq -r '.packages[] | select(.name == "calamares-garuda") | .version' mkosi.output/garuda-mokka.iso.manifest
```

### A reused layer looks stale

- Cause: the update check compares versions only. It misses same-version rebuilds and the local driver repository of `drivers`.
- Fix: `--rebuild-layer <layer>`, or `--fresh` for every layer.

### The build fails on NixOS with missing tools or keyring errors

- Cause: mkosi cannot use the NixOS host tools.
- Fix: build with `--container`, see [Building#Builder container](building.md#builder-container).

### The kernel value is refused

- Cause: `KERNEL` has no `mkosi.images/root/mkosi.conf.d/kernel-<kernel>.conf`.
- Fix: use a supported kernel or add the file.

### The build stops with "units enabled in presets but missing"

- Cause: a preset enables a unit no package in the image ships.
- Fix: correct the unit name or add the package.

### The build stops with "no valid signature by" for chaotic-keyring

- `VALIDSIG` with another fingerprint: check it on the [chaotic-aur](https://aur.chaotic.cx/) website, then update `CHAOTIC_KEY` in `lib/chaotic.sh`.
- `BADSIG` or `ERRSIG`: download again with `--refresh-keys`.
- "could not import the chaotic signing key": `ci/chaotic-key.asc` is missing or damaged.
- After a key rotation: update `ci/chaotic-key.asc` from the `chaotic-keyring` package and `CHAOTIC_KEY`.

### Arch packages fail their signature check with "unknown trust"

- Cause: the _archlinux-keyring_ of the tools tree is too old.
- Fix: bump `ToolsTreeSnapshot=` in `mkosi.conf`, see [Building#Tools tree](building.md#tools-tree).

### The tools tree fails with "required key missing from keyring"

- Cause: the _archlinux-keyring_ of the builder image is too old, or a packager key in it expired.
- Fix: bump the base tag and `ARCH_SNAPSHOT` in `ci/Containerfile`. On an Arch-based host, update _archlinux-keyring_.

### A post-build step fails inside mkosi sandbox

- Missing command: add the package to `ToolsTreePackages=` in `mkosi.conf`.
- Loop device or mount fails: compare with the host tools via `./build.sh --post <output> <edition>`.

### Packages from chaotic-aur fail their signature check during installation

- Cause: the chaotic keyring in `mkosi.sandbox/` is outdated.
- Fix:

```console
# ./build.sh --refresh-keys iso mokka
```

### The ISO build stops with "smaller than its layers"

- Cause: the ISO cannot hold the erofs layers and hash trees.
- Check: `iso-work/repart.log` in the build directory.

### A file from mkosi.extra belongs to root

- Cause: mkosi copies `mkosi.extra/` as root.
- Fix: change the owner in the layer's `mkosi.postinst.chroot`, as for `/var/lib/plasmalogin/.config` in `desktop`.

## Live ISO

Reproduce with `iso-test`, see [Testing#Live ISO](testing.md#live-iso).

### The boot stops in emergency mode

- Cause: the initrd failed to mount the layers.
- Fix: press `Enter` for a root shell (no password), then:

```console
# journalctl -b -u garuda-live-mount.service
```

### The ISO does not appear as a boot device or shows no menu

- Legacy BIOS or CSM: switch the firmware to UEFI.
- Secure Boot on with an unsigned ISO: turn Secure Boot off.
- Firmware falls back to its own menu: `mdir -/ -i <file> ::/` on the ESP (GPT partition 1 or `efiboot.img`) must list `EFI/BOOT/BOOTX64.EFI`, `EFI/Linux/garuda.efi` and `loader/loader.conf`. A signed ISO also needs `EFI/BOOT/grubx64.efi` and `EFI/BOOT/mmx64.efi`.
- _MokManager_ starts: enroll the Garuda cert, see [Architecture#Secure Boot](architecture.md#secure-boot).

`e` in the menu edits [boot options](architecture.md#boot-options).

### The live system does not find its layers

Check the `garuda-live-mount.service` messages:

- "no medium with the label": `garuda.label=` must match the volume label that `blkid` shows for the whole disk. ISO files on Ventoy must be at most two directories deep, see [Architecture#ISO file boot](architecture.md#iso-file-boot).
- "Ventoy: ...": the Ventoy partition did not mount or holds another ISO. `od -A x -t x1z /sys/firmware/efi/efivars/VentoyOsParam-*` shows the file path from offset `0x31`.
- "the layer partitions are missing": check `lsblk -o NAME,PARTLABEL`. On a CD drive, check `journalctl -b -u "systemd-loop@*"`.

### Boot stops with "the layer is damaged"

- Cause: a block does not match its dm-verity hash tree. The medium is damaged.
- Fix: check the `.sha256` file and write the ISO again, or use another stick.

### Boot stops with "does not match garuda.verity="

- Cause: the layer differs from the boot entry's build, or its hash tree is damaged.
- Fix: write the ISO again from a download matching its `.sha256`. Hand-edited entries need the `garuda.verity=` value of the same build.

### Changes are lost although persistence was set

Check the `garuda-live-mount.service` message:

- "persistence needs the image written to the stick": write the ISO with _dd_.
- "persistence needs a USB stick or disk": the ISO booted from a CD drive.
- For both: an ext4 partition `GARUDA_PERSIST` on another disk works with `persistence=any`.
- "is not the boot stick of": the disk label does not match this ISO.
- "could not add the partition": free at least 1 GiB behind the ISO.
- "could not mount": run `fsck.ext4` on `GARUDA_PERSIST` from another system.
- "no persistence partition": create `GARUDA_PERSIST`, or use `persistence=any`.

### Calamares does not start

```console
# calamares -d
```

- Error about `settings.conf` or a module: a file in `etc/calamares/` is missing or invalid YAML, see [Installer](installer.md).
- `invalid node` in `branding.desc`: the live layer ships the empty placeholder of _calamares-branding-garuda_.

### An installation failed

- Log: `/var/log/Calamares-install.log` on the installed system.
- An install that stopped early leaves no log. Run `calamares -d` to watch it.

## distrobox

### The box fails on its first start

- Cause: the image ships no pacman keyring.
- Fix:

```console
$ distrobox create --image <image> --name garuda --init \
    --pre-init-hooks "pacman-key --init && pacman-key --populate"
```

`<image>` is `registry.gitlab.com/garuda-linux/tools/image-builder/garuda-distrobox:latest` or a local copy. `podman logs garuda` shows the setup output.

### The box does not start in the current directory

- Cause: podman cannot access the host directory.
- Fix: `distrobox enter --no-workdir garuda`.

## Known issues

See [Continuous integration#Known issues](ci.md#known-issues).

## See also

- [Building](building.md)
- [Testing](testing.md)
- [Installer](installer.md)
