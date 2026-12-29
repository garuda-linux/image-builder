# Building

All builds go through `build.sh`, which runs [mkosi](https://github.com/systemd/mkosi) with the profile of the output and edition.

## Installation

Enter the development shell with `nix develop` or allow `.envrc` with [direnv](https://direnv.net/). It also installs the pre-commit hooks.

Commands run `scripts/` of the checkout directly:

| Command          | Purpose                                                                                        |
| ---------------- | ---------------------------------------------------------------------------------------------- |
| `build`          | runs `./build.sh --container` as root, `build pkg` builds [local packages](#local-packages)    |
| `boot-check`     | boots an image with _systemd-nspawn_, see [Testing](testing.md)                                |
| `distrobox-test` | checks the image in a box                                                                      |
| `oci-test`       | checks the `oci` image in podman                                                               |
| `lima-test`      | boots and checks the Lima image                                                                |
| `iso-test`       | boots a live ISO with _systemd-vmspawn_                                                        |
| `vm-test`        | boots a VM image with _systemd-vmspawn_                                                        |
| `repro-check`    | builds twice and compares, see [Testing#Reproducibility](testing.md#reproducibility)           |
| `lint`           | pre-commit, _shellcheck_, _shfmt_, _ruff_, _yamllint_, _hadolint_ and a mkosi check per output |
| `manifest-diff`  | package changes between two builds                                                             |
| `sbom`           | see [SBOM](#sbom)                                                                              |

_podman_ and _distrobox_ come from the host, because rootless podman needs its `newuidmap` wrappers.

Without the development shell:

- Arch-based host with `mkosi` 27 or later, `curl`, `gnupg`, `git` and `zstd`.
- Other build tools come from the [Tools tree](#tools-tree).
- All builds need root.
- On NixOS and other non-Arch hosts, use the [Builder container](#builder-container).

## Configuration

### Local settings

- `mkosi.local.conf` (from `mkosi.local.conf.example`): local mkosi settings such as `Incremental=no`. It overrides `mkosi.conf`, the command line overrides it.
- `.env.local` (from `.env.local.example`): `KEY=value` lines for `build`, `./build.sh`, `iso-test` and `vm-test`. The shell overrides it.
- Git ignores both.

### Repositories

- Repositories: `mkosi.sandbox/etc/pacman.conf`, order _garuda_, _core_, _extra_, _multilib_, _chaotic-aur_.
- Mirror: `mkosi.sandbox/etc/pacman.d/mirrorlist`, with `geo.mirror.pkgbuild.com` as fallback. mkosi ignores `Mirror=` while this file exists.
- The chaotic keyring and mirrorlist are downloaded into `mkosi.sandbox/` and verified against `CHAOTIC_KEY` in `lib/chaotic.sh` and `ci/chaotic-key.asc`.

### Local packages

`*.pkg.tar.zst` files in `mkosi.packages/` form the first repository `[mkosi]` and win over any repository version.

- New packages also need a `Packages=` entry.
- Remove a file once the repository has a newer version, or its layer rebuilds on every build.

```console
$ cp ~/pkgbuilds/garuda-hooks/garuda-hooks-2.16.1-2-any.pkg.tar.zst mkosi.packages/
$ build iso mokka
```

#### Build with cpb

`build pkg` builds pkgbuilds with [cpb](https://gitlab.com/garuda-linux/tools/chaotic-portable-builder) into `mkosi.packages/`:

```console
$ build pkg build garuda-hooks calamares-garuda
$ build iso mokka
```

- Repository: `--pkgbuilds <dir>`, else `$GARUDA_PKGBUILDS`, else `../pkgbuilds`. Uncommitted changes are built.
- `cpb` comes from `PATH`, else the pkgbuilds devshell. It needs a terminal and _podman_.
- Runs in `localhost/garuda-local-pkg-builder`.
- Build dependent packages in one call.
- `build pkg list`, `build pkg rm <pkgname>...` and `build pkg clean` manage `mkosi.packages/`.

#### Build from a local checkout

```console
$ build pkg build --src ../garuda-dr460nized garuda-dr460nized-git
```

- The source matching `origin` becomes a tarball of the working tree with `SKIP` checksums.
- For non-GitLab archives, set the extracted directory with `--dir <name>` if the warning guesses wrong.

## Usage

```console
# ./build.sh distrobox
# ./build.sh oci
# ./build.sh lima
# ./build.sh iso mokka
# ./build.sh vm mokka
# ./build.sh nspawn mokka
# ./build.sh uki
# ./build.sh recovery
```

`build` runs the same in the builder container:

```console
$ build iso dr460nized
```

`build` takes comma-separated editions or `all`. It continues after a failed edition and prints a summary. `--test`, `--openqa` and `--virt` need a single edition:

```console
$ build iso mokka,gnome
$ build vm all
```

Further arguments go to mkosi unchanged:

```console
# ./build.sh lima -E KERNEL=linux-lts
```

A kernel needs a `mkosi.images/root/mkosi.conf.d/kernel-<kernel>.conf` file.

### Options

Options go before the output name:

| Option                    | Effect                                                                                                          |
| ------------------------- | --------------------------------------------------------------------------------------------------------------- |
| `--fresh`                 | rebuilds every layer                                                                                            |
| `--rebuild-layer <layer>` | rebuilds the layer and those above, repeatable                                                                  |
| `--refresh-keys`          | downloads the chaotic keyring and mirrorlist again                                                              |
| `--container`             | runs the build in the builder container                                                                         |
| `--rebuild-builder`       | rebuilds the builder container image (with `--container`)                                                       |
| `--explain`               | prints which layers would be reused or rebuilt, then stops                                                      |
| `--test`, `--test=<opts>` | `build` only: tests the new image, see [Testing](testing.md#from-build)                                         |
| `--openqa`                | `build` only, `iso`: runs openQA, see [Testing](testing.md#from-build)                                          |
| `--virt`, `--virt=<opts>` | `build` only, `iso` and `vm`: starts a libvirt domain, see [Testing](testing.md#libvirt)                        |
| `--tag`, `--tag=<name>`   | `build` only, `oci` and `distrobox`: imports into podman and docker, default `localhost/garuda-<output>:latest` |
| `--notify`                | `build` only: desktop notification at the end, also with `NOTIFY=1`. Goes first, also before `test`             |

Layers: `base`, `root`, `desktop`, `live`, `drivers`, `live-initrd`.

```console
$ build --explain iso mokka
==> Would reuse the base layer
==> Would rebuild the root layer: 3 packages with updates (linux-garuda glibc mesa)
==> Would rebuild the desktop layer: the root layer is rebuilt
```

### Timings

Every build ends with a table of step durations.

### Cleaning up

`build.sh clean <level>` removes build files. Each level includes the previous ones:

| Level    | Removes                                                                                         |
| -------- | ----------------------------------------------------------------------------------------------- |
| `old`    | older image versions, `repro-check` copies                                                      |
| `layers` | layer outputs, erofs images, the OCI base blob and stamps                                       |
| `caches` | mkosi's incremental caches, keyring and repository metadata                                     |
| `all`    | downloaded packages, _shim_, the tools tree, `mkosi.workspace/`, chaotic keyring and mirrorlist |

`--yes` skips the question. Current images, `mkosi.cache/qemu` and `mkosi.packages/` are always kept.

```console
$ build clean layers
```

### Shell completion

`nix develop` loads the bash completion from `completions/`. With direnv, link it once (fish, then bash):

```console
$ ln -s "$PWD/completions/build.fish" ~/.config/fish/completions/build.fish
$ ln -s "$PWD/completions/build.bash" ~/.local/share/bash-completion/completions/build
```

### Results

In `mkosi.output/`:

| File                                                   | Content                                       |
| ------------------------------------------------------ | --------------------------------------------- |
| `garuda-distrobox/`, `garuda-oci/`                     | OCI image directories                         |
| `garuda-lima-<version>.qcow2`                          | Lima disk image, UEFI only                    |
| `garuda-<edition>-<kernel>-<version>.iso`              | live ISO with `.sha256` and `.manifest` files |
| `garuda-vm-<edition>-<version>.qcow2`                  | see [VM image](#vm-image)                     |
| `garuda-nspawn-<edition>/`                             | see [nspawn image](#nspawn-image)             |
| `garuda-<kernel>-<version>.efi`                        | see [Generic UKI](#generic-uki)               |
| `garuda-recovery-<version>.efi`, `.recovery-package/`  | see [Recovery](#recovery)                     |
| `garuda-<edition>.iso`, `garuda-lima.qcow2`            | links to the newest build                     |
| `<output>.manifest`, `garuda-<edition>.iso.manifest`   | JSON package list                             |
| `<output>.spdx.json`, `garuda-<edition>.iso.spdx.json` | SPDX 2.3 SBOM, see [SBOM](#sbom)              |
| `base/`, `root/`, `desktop/`, `live/`, `drivers/`      | the layer trees                               |

- `<version>` is `VERSION`, default the build date as `YYYYMMDD`.
- An ISO build removes older ISOs of the same edition and kernel.
- qcow2 images need QEMU 5.1 or later.

### Image tools

| Command                                          | Effect                                                                                          |
| ------------------------------------------------ | ----------------------------------------------------------------------------------------------- |
| `build ls`                                       | current images with version, age and size                                                       |
| `build which <package>`                          | configuration lines naming the package and its version per image                                |
| `build shell base\|root\|desktop [-- command]`   | shell in a layer tree with `systemd-nspawn --ephemeral`. `desktop` is the last built edition    |
| `build diff <edition> [old] [new]`               | package changes between ISO versions, see [Testing#Package changes](testing.md#package-changes) |
| `build verify <edition> [--version=<v>]`         | checks the ISO checksum and its Secure Boot signatures                                          |
| `build flash <edition> <device> [--version=<v>]` | writes the ISO to a USB stick                                                                   |

`build flash` refuses partitions, disks in use and too small disks. `--yes` skips the question:

```console
$ build flash gnome /dev/sdb
```

The build stops if a preset enables a unit missing from the image.

## VM image

`./build.sh vm <edition>` builds the installed edition as a qcow2 (`mkosi.profiles/vm`). `lib/vm.sh` sets up:

- Garuda btrfs subvolumes, a 2 GiB ESP at `/efi`, _systemd-boot_ with UKIs and the options of the edition's `bootloader.conf`
- user `garuda`, password `garuda`, sudo through `wheel`
- locale `en_US.UTF-8`, keymap `us`, time zone UTC, hostname `garuda-<edition>`
- `pacman-init.service` creates the pacman keyring on the first boot

Usage:

- Virtual size 40 GB. Root grows on boot (`/usr/lib/repart.d/50-root.conf`), so `qemu-img resize` works.
- In virt-manager use _Import existing disk image_ and UEFI firmware. Or use `vm-test`, see [Testing#VM image](testing.md#vm-image).

## nspawn image

`./build.sh nspawn <edition>` copies the `desktop` layer of the edition into `mkosi.output/garuda-nspawn-<edition>/` (`mkosi.profiles/nspawn`), a root directory for `systemd-nspawn --boot`. It is not published.

- `60-nspawn.preset` turns off the display manager, _NetworkManager_ and the units for hardware, clock and file systems. `systemd-networkd` configures the `host0` interface.
- `pacman-init.service` creates the pacman keyring on the first boot.
- It has no user and no password. The user of the image adds them, for example _systemd-claude_.
- The kernel of the `root` layer is included, but not used.

## Generic UKI

`./build.sh uki` packs the `root` kernel and `/boot/initramfs-<kernel>-fallback.img` into a UKI (`lib/uki.sh`) that boots any install. `./build.sh uki -E KERNEL=linux-garuda-eac` builds the Easy Anti-Cheat UKI. See [Signing](#signing).

| UKI                                     | Menu title                        | Command line                                                                                                                                                             |
| --------------------------------------- | --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `garuda-linux-garuda-<version>.efi`     | `<PRETTY_NAME> (generic)`         | `rw rootflags=subvol=@,x-systemd.device-timeout=0 luks.crypttab=no rd.modules_load=vfat`                                                                                 |
| `garuda-linux-garuda-eac-<version>.efi` | `<PRETTY_NAME> (Easy Anti-Cheat)` | the same, plus `lockdown=integrity module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1 intel_iommu=on iommu.passthrough=0 lsm=landlock,lockdown,yama,integrity,bpf` |

- Under Secure Boot, extra command line options are ignored.
- No `root=`. The root needs the x86-64 root partition type, see [Installer](installer.md#installation-process).
- An encrypted root opens as `/dev/mapper/root`.
- Installs with `/dev/mapper/luks-…` in `/etc/fstab` end in emergency mode. Use `UUID=`, see [Installer#Encryption](installer.md#encryption).
- Missing modules such as `zram` leave the boot degraded.
- The EAC UKI boots `linux-garuda-eac` of the [linux-garuda](https://gitlab.com/garuda-linux/applications/linux-garuda) repository. It loads no DKMS modules and disables hibernation.
- _systemd-boot_ 263 hides the EAC UKI without Secure Boot or a TPM (`CONDITION_SECUREBOOT=`, `CONDITION_TPM=`). Its `IMAGE_ID` sorts it after the installed kernels. Both need the UKI in `EFI/Linux`.
- `garuda-<kernel>.efi` links to the newest build.
- The generic run also signs systemd-boot of the root into `systemd-bootx64.efi.signed`.
- Installed systems get them from `garuda-uki`, `garuda-uki-eac` and `systemd-boot-garuda-signed` of [pkgbuilds](https://gitlab.com/garuda-linux/pkgbuilds).

## Recovery

`./build.sh recovery` builds the `recovery` layer and packs it (`lib/recovery.sh`):

1. The tree becomes a _zstd_ cpio initrd, without the pacman database and the kernel.
2. _ukify_ combines it with the _linux-lts_ kernel into `garuda-recovery-<version>.efi`. See [Signing](#signing).
3. _makepkg_ wraps the UKI into `.recovery-package/garuda-recovery-<version>-1-any.pkg.tar.zst` with `mkosi.images/recovery/package/`. A signed build adds _shim_, _MokManager_ and the enrollment certificate.

An ISO build runs these steps before the other layers are built, because the `live` layer takes the package through `ExtraTrees=`. This means that a rebuild of the `recovery` layer also rebuilds the `live` layer. If the `recovery` layer is reused, the ISO keeps the package of the earlier build. See [Recovery](recovery.md) for how it works on an installed system.

## Signing

With `SB_KEY` and `SB_CERT` set, `build.sh` signs the ISO boot chain, the generic UKI and the recovery.

| Variable     | Content                                                     |
| ------------ | ----------------------------------------------------------- |
| `SB_KEY`     | PEM private key file, or a `pkcs11:` URI                    |
| `SB_CERT`    | PEM signing certificate                                     |
| `SB_CA_CERT` | optional PEM CA certificate of `SB_CERT`, the one to enroll |

```console
# SB_KEY=/path/to/signer.key SB_CERT=/path/to/signer.crt SB_CA_CERT=/path/to/ca.crt ./build.sh iso mokka
```

Test CA and signing key:

```console
$ openssl req -new -x509 -newkey rsa:4096 -nodes -days 7300 -subj "/CN=Garuda test CA/" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" -keyout ca.key -out ca.crt
$ openssl req -new -newkey rsa:4096 -nodes -subj "/CN=Garuda test signer/" -keyout signer.key -out signer.csr
$ printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=codeSigning\n' >signer.ext
$ openssl x509 -req -in signer.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 -extfile signer.ext -out signer.crt
```

- A self-signed `SB_CERT` without `SB_CA_CERT` also works. A new key then needs a new enrollment on every machine.
- `build.sh` stops when `SB_CERT` is not issued by `SB_CA_CERT` or does not match `SB_KEY`.
- `pkcs11:` keys only work for builds on the host.
- Boot chain and ESP layout: [Architecture#Secure Boot](architecture.md#secure-boot).

## Incremental builds

`build.sh` reuses every layer whose stamp in `mkosi.output/.stamps/` did not change.

```mermaid
flowchart TD
  start([next layer]) --> fresh{--fresh or --rebuild-layer?}
  fresh -- yes --> rebuild[remove the output, mkosi rebuilds it]
  fresh -- no --> exists{output exists?}
  exists -- no --> rebuild
  exists -- yes --> below{layer below rebuilt?}
  below -- yes --> rebuild
  below -- no --> stamp{stamp unchanged?}
  stamp -- no --> rebuild
  stamp -- yes --> updates{package updates in the repositories?}
  updates -- yes --> rebuild
  updates -- no --> reuse[reuse the output]
  rebuild --> erofs_new[ISO: make its erofs image again]
  reuse --> key{ISO: erofs key unchanged?}
  key -- yes --> erofs_reuse[reuse the erofs image]
  key -- no --> erofs_new
```

`build.sh` sets `GARUDA_BUILD_<LAYER>=1` (for example `GARUDA_BUILD_LIVE_INITRD`) only for layers to rebuild. `Dependencies=` are in `mkosi.conf.d/00-dependency.conf`.

> [!NOTE]
> `mkosi summary` and `mkosi build` without these variables see no layers. Pass them with `--environment`, as `scripts/lint.sh` does.

Caches: `mkosi.output/.erofs/`, `mkosi.output/.oci-cache/`, `mkosi.cache/packages/`.

### Package updates

A layer with package updates is rebuilt with every layer above:

```
==> Rebuilding the live layer: 1 packages with updates (calamares-garuda)
```

```mermaid
flowchart LR
  conf[mkosi.sandbox/etc/pacman.conf] --> sync[pacman -Sy in the tools tree]
  sync --> meta[(mkosi.cache/key~main.metadata.cache)]
  meta --> mk[mkosi build installs from it]
  meta --> qu[pacman -Qu]
  out[(layer output: var/lib/pacman/local)] --> qu
  cache[(mkosi cache tree of base, live-initrd)] --> qu
  qu -->|updates| rb[rebuild the layer and the layers above]
  qu -->|updates in the cache tree| drop[remove the mkosi cache of the layer]
  qu -->|none| reuse[reuse the layer]
```

- The check needs the network.
- The first build skips the check and builds every layer.

> [!NOTE]
> The check sees only versions. A package rebuilt under the same version needs `--rebuild-layer`, for example `./build.sh --rebuild-layer drivers iso mokka`.

## Compression

`ISO_COMPRESSION` sets the compression of the erofs layer images:

| Value            | Compression                   | Use                                                   |
| ---------------- | ----------------------------- | ----------------------------------------------------- |
| `fast` (default) | lz4                           | local builds                                          |
| `balanced`       | zstd level 3, 64 KiB clusters | the continuous integration, see [CI#Jobs](ci.md#jobs) |
| `max`            | zstd level 19, 1 MiB clusters | releases, much slower                                 |

```console
# ISO_COMPRESSION=max ./build.sh iso mokka
```

`build` passes `VERSION` and `ISO_COMPRESSION` through _sudo_.

## Reproducible builds

All timestamps are `SOURCE_DATE_EPOCH`, default the last commit time. `build` does not pass it on.

> [!NOTE]
> Reused layers keep the time of the build that made them. For an ISO that a second, independent build reproduces, build with `--fresh` from a clean commit. `repro-check` builds twice and compares the results, see [Testing#Reproducibility](testing.md#reproducibility).

| File                                         | Fix                                                                        |
| -------------------------------------------- | -------------------------------------------------------------------------- |
| `/var/cache/ldconfig/aux-cache`              | `RemoveFiles=` in every image that installs packages                       |
| `/etc/garuda/garuda-config-agent/configs.db` | `PYTHONHASHSEED=0` (`Environment=` and `PassEnvironment=` in `mkosi.conf`) |
| `/opt/ght/gnupg/`                            | a temporary keyring, `SigLevel = Never` for the driver repository          |
| `/opt/ght/pkg/ght.{db,files}.tar.gz`         | repacked with sorted entries and `SOURCE_DATE_EPOCH`                       |

## SBOM

`scripts/sbom.py` (`sbom` in the development shell) turns a package manifest into an SPDX 2.3 SBOM. `build.sh` writes one next to every manifest. Package URLs look like `pkg:alpm/garuda/acl@2.4.0-1?arch=x86_64`. License fields are `NOASSERTION`.

```console
$ sbom mkosi.output/garuda-lima.manifest garuda-lima 20261107 >garuda-lima.spdx.json
```

## Tools tree

mkosi and `build.sh` use the Arch Linux tools in `mkosi.tools/` (`ToolsTree=` in `mkosi.conf`).

- Versions come from the Arch Linux archive at `ToolsTreeSnapshot=`.
- Extra tools go into `ToolsTreePackages=`.
- The host must be Arch-based or the builder container.

> [!NOTE]
> Bump `ToolsTreeSnapshot=` now and then. Packages signed by a packager key newer than the snapshot fail their signature check.

## Builder container

`--container` runs `build.sh` in the `ci/Containerfile` image, as CI does:

```console
# ./build.sh --container iso mokka
```

When `ci/Containerfile` changed since the image was built, `BUILDER_UPDATE` decides:

| Value           | Effect                                                         |
| --------------- | -------------------------------------------------------------- |
| `ask` (default) | asks whether to rebuild, without a terminal it warns and keeps |
| `yes`           | rebuilds without asking                                        |
| `no`            | keeps the image without checking                               |

`--rebuild-builder` always rebuilds. `build` passes `BUILDER_UPDATE` through _sudo_.

> [!NOTE]
> On NixOS, mkosi cannot use the host tools.

## See also

- [Testing](testing.md)
- [Troubleshooting](troubleshooting.md)
- `mkosi(1)`: [mkosi documentation](https://github.com/systemd/mkosi/blob/main/mkosi/resources/man/mkosi.1.md)
