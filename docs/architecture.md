# Architecture

image-builder builds every Garuda image from one set of [mkosi](https://github.com/systemd/mkosi) layers. It replaces garuda-tools _buildiso_ and the [iso-profiles](https://gitlab.com/garuda-linux/tools/iso-profiles).

## Layers

Each layer is an mkosi sub-image in `mkosi.images/`. It starts from a copy of the layer below (`BaseTrees=`) and adds its packages:

```mermaid
flowchart LR
  subgraph layers [Layers]
    base --> root --> desktop
    desktop --> live
    root --> drivers
    root -. kernel modules .-> initrd[live-initrd]
    recovery
  end

  subgraph outputs [Outputs]
    distrobox[distrobox OCI image]
    lima[Lima disk]
    vm[VM image]
    nspawn[nspawn root]
    uki[generic UKI]
    rec[recovery UKI and package]
    iso[live ISO]
  end

  base ==> distrobox
  root ==> lima
  desktop ==> vm
  desktop ==> nspawn
  root ==> uki
  recovery ==> rec
  recovery -. garuda-recovery package .-> live
  root & desktop & drivers & live ==> iso
  initrd ==> iso
```

`./build.sh iso mokka` runs these steps:

```mermaid
sequenceDiagram
  participant B as build.sh (host or container)
  participant T as tools tree (mkosi sandbox)
  participant M as mkosi build
  B->>B: options, Secure Boot check, chaotic keyring
  B->>B: cert tree for the root layer
  B->>T: build.sh --packages: sync the repository databases, pacman -Qu per layer
  T-->>B: packages with updates per layer
  B->>B: decide per layer: reuse or rebuild (stamps, updates, --rebuild-layer)
  B->>M: GARUDA_BUILD_* =1 for the rebuilt layers only
  M-->>B: new layer trees in mkosi.output/
  B->>B: write the stamps
  B->>T: build.sh --post: preset check, then the output step
  T-->>B: ISO, disk image or UKI, SBOM
```

| Layer         | Content                                                              | iso-profiles source                           |
| ------------- | -------------------------------------------------------------------- | --------------------------------------------- |
| `base`        | Userland without kernel or boot loader                               | `shared/Packages-Root` (part)                 |
| `root`        | Kernel, firmware, boot loaders, file system and disk tools           | `shared/Packages-Root` (part)                 |
| `desktop`     | Shared desktop packages and files, plus the edition                  | `Packages-Desktop-Common`, `Packages-Desktop` |
| `live`        | Live session and installer, plus the edition                         | `Packages-Live`, `live-overlay-common`        |
| `drivers`     | Offline driver repository in `/opt/ght/pkg`, on `root`               | `shared/Packages-Mhwd`                        |
| `live-initrd` | Initrd of the live ISO, a systemd initrd made by mkosi               | the garuda-tools _miso_ dracut module         |
| `recovery`    | Recovery of installs, on no other layer, see [Recovery](recovery.md) | none                                          |

- `base` has `[garuda]`, `[multilib]` and `[chaotic-aur]` in `/etc/pacman.conf`. It applies a copy of the `pacman.yaml` rule of _garuda-common-settings_ and records it in `/etc/garuda/garuda-config-agent/configs.db`.
- When that rule changes, update the copy in `mkosi.images/base/mkosi.extra/usr/share/image-builder/`.
- Each layer is a full tree in `mkosi.output/<layer>/`. `Overlay=yes` would drop changed files such as `/etc/passwd`.

A layer directory can hold:

- `mkosi.conf`, `mkosi.conf.d/`: packages and settings. `50-extra.conf` holds the `>extra` packages.
- `mkosi.extra/`: files and systemd presets.
- `mkosi.postinst.chroot`: runs in the layer. `root`, `desktop`, `live` and `recovery` then run `mkosi.shared/cleanup.chroot`.
- `mkosi.profiles/<edition>/`: see [Editions](editions.md).

## Outputs

An output is an mkosi profile in `mkosi.profiles/`:

| Output      | Profile                     | Built from                                  | Result in `mkosi.output/`                             |
| ----------- | --------------------------- | ------------------------------------------- | ----------------------------------------------------- |
| `distrobox` | `mkosi.profiles/distrobox/` | `base`                                      | `garuda-distrobox/`, an OCI image directory           |
| `oci`       | `mkosi.profiles/oci/`       | `base`                                      | `garuda-oci/`, an OCI image directory                 |
| `lima`      | `mkosi.profiles/lima/`      | `root`                                      | `garuda-lima-<version>.qcow2`                         |
| `nspawn`    | `mkosi.profiles/nspawn/`    | `desktop`                                   | `garuda-nspawn-<edition>/`, a root directory          |
| `iso`       | `mkosi.profiles/iso/`       | all layers but `recovery`, plus its package | `garuda-<edition>-<kernel>-<version>.iso`             |
| `uki`       | `mkosi.profiles/uki/`       | `root`                                      | `garuda-<kernel>-<version>.efi`                       |
| `recovery`  | `mkosi.profiles/recovery/`  | `recovery`                                  | `garuda-recovery-<version>.efi`, `.recovery-package/` |

`build.sh` parses the command line and calls the parts in `lib/`:

| File                | Part                                                           |
| ------------------- | -------------------------------------------------------------- |
| `lib/chaotic.sh`    | chaotic keyring and mirrorlist, signature check                |
| `lib/layers.sh`     | mkosi call, layer stamps and reuse, preset check, SBOM         |
| `lib/disk.sh`       | disk images: btrfs layout, fstab, systemd-boot and UKIs, qcow2 |
| `lib/lima.sh`       | Lima disk on top of `lib/disk.sh`                              |
| `lib/vm.sh`         | VM image of an edition: user, locale, snapshots                |
| `lib/secureboot.sh` | Secure Boot signing, shim download, cert for the root layer    |
| `lib/uki.sh`        | UKIs of the root layer, generic and Easy Anti-Cheat            |
| `lib/recovery.sh`   | recovery UKI and the `garuda-recovery` package                 |
| `lib/iso.sh`        | live ISO: layer diffs, erofs, dm-verity, repart                |
| `lib/container.sh`  | the builder container (`--container`)                          |
| `lib/oci.sh`        | OCI images: `base` as the shared first layer, the rest second  |

## Live ISO

A GPT image made by _systemd-repart_, like [KDE Linux](https://invent.kde.org/kde-linux/kde-linux). It boots _systemd-boot_ with UEFI from USB and CD. No BIOS.

`build.sh` assembles it:

1. Layer diffs as overlayfs whiteouts. `root` stays whole. `drivers` holds `/opt/ght` alone, with the driver packages the edition's `desktop` lacks. The build stops when `drivers` differs from `root` outside `/opt/ght`.
2. One _erofs_ image and _dm-verity_ hash tree per layer (`veritysetup format`). Salt and UUIDs derive from the layer name and `SOURCE_DATE_EPOCH`.
3. The initrd comes from `live-initrd` (`Include=mkosi-initrd`), with `dm-verity`, `loop`, USB, SD card and ATA drivers.
   - _bootvine_ shows boot jobs on `tty12` inside _kmscon_.
   - `garuda-bootvine-kmscon` (`desktop` and live initrd) has the font, the `bootvine.service.d` and `bootvine-shutdown.service.d` drop-ins and a dracut module.
   - The palette is in `etc/kmscon/bootvine.toml` of the edition profile. An optional `etc/bootvine.toml` assigns its slots to parts of the screen. Editions share `live-initrd`, so the UKI gets both files as an extra initrd.
   - If kmscon fails, `/usr/lib/garuda/bootvine-kmscon` runs plain _bootvine_ on `tty12`.
4. One UKI, `EFI/Linux/garuda.efi`, with one profile and `.cmdline` per boot entry (`ukify --profile`, `--join-profile`).
   - Entries: open source and NVIDIA, each normal, `copytoram` and persistence, plus "verify the medium". Profile 0 is the default.
   - `boot_profiles` in `lib/iso.sh` can give an entry a `CONFIRM=` or `CONDITION_*=` key (_systemd-boot_ 263). The persistence entries ask for `YES`, since they write to the USB stick.
   - _systemd-boot_ reads these keys only from UKIs in `EFI/Linux`, not from entries of `bootctl link`.
   - Menu titles: `Garuda Linux <edition> (<title>)`.
   - The FAT ESP holds the UKI, the boot loader and _memtest86+_ in `EFI/garuda/`, see [Secure Boot](#secure-boot).
5. _systemd-repart_ writes the image from `iso-work/repart.d/` with `CopyBlocks=`.
   - Non-root layers need the no-auto flag (bit 63), or `systemd-dissect` refuses the image.
   - The command line has `rd.systemd.gpt_auto=0`.
   - Padding to 2048-byte sectors is for VirtualBox.

| Partition               | Type                     | Content                    |
| ----------------------- | ------------------------ | -------------------------- |
| ESP                     | `esp`                    | `efiboot.img`              |
| `garuda-root`           | `root`, read-only        | erofs image of `root`      |
| `garuda-root-verity`    | `root-verity`, read-only | its dm-verity hash tree    |
| `garuda-<layer>`        | `linux-generic`, no-auto | erofs image of the layer   |
| `garuda-<layer>-verity` | `linux-generic`, no-auto | dm-verity hash tree of it  |
| `GARUDA_PERSIST`        | own type                 | added on the stick at boot |

At boot:

1. _systemd-boot_ passes `garuda.label=<label>` (volume label, for example `GARUDA_MOKKA_20261107`) and `garuda.verity=<layer>:<hash>,...`. No `root=`.
2. `garuda-live-mount.service` (`mkosi.images/live-initrd/mkosi.extra/`) finds the disk by label. CD drives go through `systemd-loop@.service`. Otherwise see [ISO file boot](#iso-file-boot).
3. It mounts each layer through dm-verity under `/run/garuda/layers/<layer>`.
4. `/sysroot` is an overlayfs of `live`, `drivers`, `desktop`, `root` plus the writable layer. `61-garuda-live-hide.rules` sets `UDISKS_IGNORE` on the ISO's devices.
5. `run-garuda-install.mount` mounts `desktop` and `root` at `/run/garuda/install` for the installer.

```mermaid
flowchart BT
  subgraph medium [ISO partitions]
    pr[garuda-root] --- vr[garuda-root-verity]
    pd[garuda-desktop] --- vd[garuda-desktop-verity]
    pm[garuda-drivers] --- vm[garuda-drivers-verity]
    pl[garuda-live] --- vl[garuda-live-verity]
  end

  subgraph verity ["dm-verity devices, root hashes from garuda.verity="]
    dr[root] & dd[desktop] & dm[drivers] & dl[live]
  end

  pr --> dr
  pd --> dd
  pm --> dm
  pl --> dl

  subgraph sysroot ["/sysroot, overlayfs"]
    direction BT
    lr[root, lowest] --> ld[desktop] --> lm[drivers] --> ll[live] --> rw[writable layer: RAM or GARUDA_PERSIST]
  end

  dr --> lr
  dd --> ld
  dm --> lm
  dl --> ll
  dr & dd -. read-only .-> inst["/run/garuda/install, for the installer"]
```

### Boot options

Add them with `e` in the _systemd-boot_ menu. With Secure Boot on, only the signed command line counts.

| Option                     | Effect                                                                                                          |
| -------------------------- | --------------------------------------------------------------------------------------------------------------- |
| `checksum`                 | reads every layer once through dm-verity before mounting. Set on the copytoram and "verify" entries.            |
| `copytoram`                | copies the layer partitions to RAM. Needs their size plus 2 GiB free RAM, else boots from the medium.           |
| `copytoram_size=<size>`    | size of the RAM disk for `copytoram`, default `75%`                                                             |
| `overlay_root_size=<size>` | size of the writable layer, default `75%`                                                                       |
| `persistence`              | keeps the writable layer on the boot stick, see [Persistence](#persistence)                                     |
| `persistence=any`          | as `persistence`, but also accepts a partition on another disk                                                  |
| `garuda.verity=<list>`     | `<layer>:<hash>` per layer, comma-separated, written by `build.sh`. The boot stops on a missing or wrong layer. |

- `checksum` and `copytoram` also take `<option>=y`.
- `<size>` takes tmpfs sizes, for example `8G` or `50%`.
- `garuda.verity=` resists tampering only in a signed build.

### Secure Boot

`build.sh` signs the ISO boot chain when `SB_KEY` and `SB_CERT` are set (`lib/secureboot.sh`). Unsigned, _systemd-boot_ is `EFI/BOOT/BOOTX64.EFI` directly.

| Variable     | Content                                                              |
| ------------ | -------------------------------------------------------------------- |
| `SB_KEY`     | PEM private key file, or a `pkcs11:` URI (OpenSSL `pkcs11` provider) |
| `SB_CERT`    | PEM signing certificate                                              |
| `SB_CA_CERT` | optional PEM CA cert of `SB_CERT`, enrolled instead of it            |

The ESP of a signed ISO:

| Path                               | Content                                                                        |
| ---------------------------------- | ------------------------------------------------------------------------------ |
| `EFI/BOOT/BOOTX64.EFI`             | Fedora's _shim_, signed by the Microsoft UEFI CA, pinned by sha512             |
| `EFI/BOOT/mmx64.efi`               | _MokManager_ from the same package                                             |
| `EFI/BOOT/grubx64.efi`             | _systemd-boot_ of the live tree, signed with `SB_KEY`. _shim_ starts this name |
| `EFI/Linux/garuda.efi`             | the UKI with all boot profiles, signed with `SB_KEY`                           |
| `EFI/garuda/memtest86x64.efi`      | _memtest86+_, signed with `SB_KEY`                                             |
| `EFI/garuda/garuda-secureboot.cer` | the enrollment cert (`SB_CA_CERT`, or `SB_CERT`) in DER form, for _MokManager_ |

```mermaid
flowchart TD
  fw[UEFI firmware, Secure Boot on] -->|db: Microsoft UEFI CA| shim[shim, BOOTX64.EFI]
  shim -->|MOK list: Garuda CA| sdb[systemd-boot, grubx64.efi]
  shim -. cert not enrolled yet .-> mm[MokManager: enroll EFI/garuda/garuda-secureboot.cer, reboot]
  mm -.-> shim
  sdb -->|shim protocol, MOK list| uki[garuda.efi: kernel, microcode, initrd, signed .cmdline per profile]
  sdb -->|shim protocol| mt[memtest86+]
  uki -->|garuda.verity= in the signed .cmdline| vt[dm-verity root hash of each layer]
  vt -->|every block read| layers[erofs layers root, desktop, drivers, live]
```

- First boot with Secure Boot on: in _MokManager_ choose _Enroll key from disk_, pick `EFI/garuda/garuda-secureboot.cer`, confirm and reboot.
- Signed builds put the cert at `/usr/share/garuda/secureboot/garuda-secureboot.crt` in `root`.
- `build.sh` checks that key, cert and CA match, and every signature with `sbverify`.
- `pkcs11:` keys work only on the host, not with `--container`.

#### Installed systems

Local UKIs are unsigned. `garuda-secureboot-sdboot` (`root` layer) sets up Secure Boot with _sbctl_. Put the firmware into Setup Mode, then run:

```
# garuda-secureboot-sdboot --install
```

`--install`:

1. Creates keys with `sbctl create-keys`, unless they exist.
2. Appends a `[UKI]` section with the _sbctl_ `db` key and `SecureBootSigningTool=sbsign` to `/etc/kernel/uki.conf` (_sbctl_ 0.18 rejects _systemd-sbsign_).
3. Rebuilds the UKIs and snapshot entries.
4. Copies systemd-boot signed by Garuda (`systemd-boot-garuda-signed`) to `systemd-bootx64.efi.signed` and runs `bootctl install --no-variables`. Its pacman hook does the same on updates, once the CA is in `db`. Other EFI binaries need confirmation.
5. Fails if a UKI lacks a `.cmdline` section.
6. Enrolls the keys with `sbctl enroll-keys --microsoft --custom`, with the Garuda CA for systemd-boot and the [generic UKIs](building.md#generic-uki). With keys already enrolled, it appends the CA to `db` before step 2 instead.

Then turn Secure Boot on.

- _systemd-stub_ then ignores edited command lines, `options` in Type 1 entries and `bootctl set-oneshot`.
- The key lies in `/var/lib/sbctl/keys`. Encrypt the root file system.

- No arguments: prints the state.
- `--uninstall` stops signing. It needs Secure Boot off. The keys stay enrolled.
- GRUB installs use `garuda-secureboot` instead. The packages conflict.

### ISO file boot

For [Ventoy](https://www.ventoy.net) and similar, `garuda-live-mount` looks for:

1. the disk with the volume label (_dd_ or CD drive),
2. the EFI variable `VentoyOsParam` (`ventoy_os_param` in `VtoyTool/vtoytool.h` of Ventoy),
3. `*.iso` files two directories deep on USB sticks and SD cards.

- It mounts the file system read-only at `/run/garuda/image-fs`. exFAT, NTFS, ext4, XFS, UDF and FAT work.
- The file must carry the volume label and match `garuda.verity=`.
- No persistence. copytoram does not free the stick.

### Persistence

- Uses an ext4 partition labelled `GARUDA_PERSIST` on the boot stick. Other disks need `persistence=any`.
- One directory per ISO volume label. Remove old ones by hand.
- If missing, _systemd-repart_ creates it from `/usr/lib/garuda-live/repart.d/` in free space. Needs 1 GiB. If that fails, changes stay in RAM for that boot.

> [!WARNING]
> The first boot with `persistence` writes a new partition table entry to the USB stick. Writing the ISO to the stick again removes the partition and everything on it.

## Settings from garuda-tools

| garuda-tools                             | image-builder                                               |
| ---------------------------------------- | ----------------------------------------------------------- |
| `garuda-tools.conf`                      | `mkosi.conf`, overridden by `mkosi.local.conf`              |
| `kernel`                                 | `Environment=KERNEL=` or `-E KERNEL=<kernel>`               |
| `kernel` in an edition                   | `EDITION_KERNEL` in `lib/iso.sh`                            |
| `build_mirror`                           | `mkosi.sandbox/etc/pacman.d/mirrorlist`                     |
| `dist_branding`                          | `ImageId=`                                                  |
| `dist_timestamp`                         | `VERSION` environment variable, default today as `YYYYMMDD` |
| `extra=false`                            | `[Match] Profiles=!kde-lite` in the `50-extra.conf` files   |
| `enable_systemd`, `disable_systemd`      | systemd preset files                                        |
| `configure_calamares`                    | static files, see [Installer](installer.md)                 |
| build-time fixes (`clean_up_image` etc.) | `mkosi.postinst.chroot` of the `root` and `desktop` layers  |

## Pacman keyring

The images ship no pacman keyring.

| System                        | Keyring made by                                          |
| ----------------------------- | -------------------------------------------------------- |
| Lima, VM and nspawn image     | `pacman-init.service` on the first boot                  |
| distrobox, also with `--init` | the `--pre-init-hooks` option at box creation            |
| live ISO                      | `garuda-live-keyring.service`                            |
| installed system              | the Calamares _postcfg_ module                           |
| `oci` image                   | `mkosi.profiles/oci/mkosi.postinst.chroot` at build time |

- `repro-check` skips the `oci` image.
- `/opt/ght/pacman-ght.conf` has `SigLevel = Never`. dm-verity protects the layer.

## DNS

_systemd-resolved_, set up in `mkosi.extra/` of `base`:

| File                                          | Purpose                                                                                   |
| --------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `/etc/resolv.conf`                            | link to `../run/systemd/resolve/stub-resolv.conf`, replaces the plain file of the package |
| `/etc/systemd/resolved.conf.d/50-garuda.conf` | Quad9 as the only fallback server, `DNSOverTLS=opportunistic`, `MulticastDNS=no`          |

- `ln` in `mkosi.postinst.chroot` fails with "Device or resource busy" (`WithNetwork=yes`). Ship the link in `mkosi.extra/`.
- `90-systemd.preset` enables `systemd-resolved.service`.
- mDNS stays with _avahi_ and `nss-mdns` (`mdns_minimal` in `/etc/nsswitch.conf`).
- The Calamares _networkcfg_ module copies the link.

## systemd-boot

- New installs and Lima boot one UKI per kernel. The ISO: see [Live ISO](#live-iso).
- `garuda-systemd-boot` and `snapper-support-sdboot` do nothing while `bootctl is-installed` fails.

### Kernel UKIs

The `root` layer installs `garuda-systemd-boot`:

| File                                                            | Purpose                                                                       |
| --------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| `/etc/kernel/install.conf`                                      | `layout=uki`, the UKI is built by _ukify_                                     |
| `/etc/kernel/tries`                                             | `3` boot tries, _sbctl_ reads them only from here                             |
| `/etc/kernel/uki.conf`                                          | _ukify_ settings, see [Installed systems](#installed-systems)                 |
| `/usr/lib/kernel/install.d/95-garuda-fallback.install`          | second UKI with `initramfs-<pkgbase>-fallback.img`                            |
| `/usr/share/libalpm/hooks/95-garuda-kernel-install.hook`        | after `90-dracut-install.hook`, runs `/usr/lib/garuda/kernel-install-uki add` |
| `/usr/share/libalpm/hooks/61-garuda-kernel-install-remove.hook` | runs `kernel-install remove` for a removed kernel                             |
| `/usr/lib/systemd/system-preset/80-garuda-systemd-boot.preset`  | enables `systemd-boot-update.service`                                         |

- `garuda-boot-check.service` (`desktop`) holds `boot-complete.target` until the display manager runs ([Automatic Boot Assessment](https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/)).
- Without a display manager, run `systemctl disable garuda-boot-check.service`, or new UKIs sort last.
- `kernel-install-uki` uses the initramfs in `/boot` and `/etc/kernel/cmdline`, and writes to `EFI/Linux/`.
- `dracut-rebuild` (garuda-dracut-support 1.9.2 or later) also runs `kernel-install-uki add`.

### Snapshot entries

`snapper-support-sdboot` (`desktop`) gives each snapshot of `/` a boot entry, except _snap-pac_ `post`:

1. `/usr/lib/snapper/plugins/50-snapper-sdboot` starts `snapper-sdboot.service` on snapshot changes.
2. `snapper-sdboot sync` builds one UKI per kernel, initramfs and command line, `EFI/snapper-sdboot/<pkgbase>-<version>-<hash>/snapshots.efi`, and next to it one PE addon per snapshot, `<number>.addon.efi` (`rootflags=subvol=@/.snapshots/<number>/snapshot`). `50btrfs-snapshot-overlay` makes the snapshot writable in RAM.
3. `loader/entries/snapper-sdboot-<number>.conf` adds the addon with `extra`, sort key `snapper-sdboot`. This needs _systemd-boot_ 263 on the ESP. Until then `sync` changes nothing.
4. Without its addon, the UKI names a subvolume that does not exist. The boot then fails instead of starting the normal system.

The installer adds a "Fresh install" snapshot, see [Installer#Installation process](installer.md#installation-process).

- Pinned snapshots come first, then the newest.
- `/etc/snapper-sdboot.conf` sets `FREE_SPACE_FLOOR_MIB` (512 MiB), `MAX_GROUPS` (10) and skipped types. Groups beyond them get no entries.
- `sdboot=pin` pins only the entry. snapper's cleanup still deletes the snapshot.

Commands:

- `snapper-sdboot pin <number>...` and `snapper-sdboot unpin <number>...` set and remove the pin.
- `snapper-sdboot pins` prints the pinned snapshots.
- `snapper-sdboot list` prints the entries and marks pinned ones.
- `snapper-sdboot boot-once <number>` boots the snapshot once with `bootctl set-oneshot`. `--reboot` reboots right away.
- `snapper-sdboot reset-saved` clears `LoaderEntryLastBooted` if it names a snapshot. `snapper-sdboot-reset-saved.service` runs it each boot (`default @saved` in `loader.conf`, see [Installer#Encryption](installer.md#encryption)).

## See also

- [Building](building.md)
- [Editions](editions.md)
- [mkosi documentation](https://github.com/systemd/mkosi/blob/main/mkosi/resources/man/mkosi.1.md)
- [KDE Linux](https://invent.kde.org/kde-linux/kde-linux), the reference for the layer layout
- [archiso](https://gitlab.archlinux.org/archlinux/archiso), the reference for the hybrid ISO
