# Building

All builds go through `build.sh`. It runs [mkosi](https://github.com/systemd/mkosi) with the profile of the output (and of the edition for ISOs and VM images), then finishes the Lima disk or assembles the ISO.

## Installation

The development shell provides the build and test commands. Enter it with `nix develop`, or allow the `.envrc` file with [direnv](https://direnv.net/). The shell also installs the pre-commit hooks.

Each command runs a script of the `scripts/` directory in the checkout, so changes to a script apply without entering the shell again:

| Command          | Purpose                                                                                                                                  |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `build`          | runs `./build.sh --container` as root with the given arguments, `build pkg` builds local packages, see [Local packages](#local-packages) |
| `boot-check`     | boots an image with _systemd-nspawn_, see [Testing](testing.md)                                                                          |
| `distrobox-test` | creates a box from the built image and checks it                                                                                         |
| `oci-test`       | checks the `oci` image in podman containers without systemd                                                                              |
| `lima-test`      | boots the Lima image and checks it                                                                                                       |
| `iso-test`       | boots a live ISO with _systemd-vmspawn_                                                                                                  |
| `vm-test`        | boots the VM image of an edition with _systemd-vmspawn_                                                                                  |
| `repro-check`    | builds twice and compares the outputs, see [Testing#Reproducibility](testing.md#reproducibility)                                         |
| `lint`           | runs the pre-commit hooks, _shellcheck_, _shfmt_, _ruff_, _yamllint_, _hadolint_ and a mkosi check of every output and edition           |
| `manifest-diff`  | lists the package changes between two builds                                                                                             |
| `sbom`           | writes the SPDX SBOM of a package manifest, see [SBOM](#sbom)                                                                            |

_podman_ and _distrobox_ come from the host system, because rootless podman needs the `newuidmap` wrappers of the system.

To build without the development shell, install the `mkosi` package (version 27 or later) on an Arch-based host. The other build tools come from the mkosi tools tree, see [Tools tree](#tools-tree). The host also needs `curl`, `gnupg`, `git` and `zstd` for the chaotic keyring and the build time stamp. All builds need root, because mkosi, loop devices and the mounts of the Lima disk need it.

On hosts without the Arch tools, such as NixOS, build inside the builder container, see [Builder container](#builder-container).

## Configuration

### Local settings

To change settings only on this machine, copy `mkosi.local.conf.example` to `mkosi.local.conf`, for example to set another kernel or `Incremental=no`. Git ignores the file. Options on the command line win over it, and it wins over `mkosi.conf`.

Environment variables of the build and the tests go into `.env.local`, a copy of `.env.local.example`, which lists them all. `build`, `./build.sh`, `iso-test` and `vm-test` read it. The shell wins over the file. Lines are `KEY=value`, without expansion. Git ignores the file.

### Repositories

The build repositories are in `mkosi.sandbox/etc/pacman.conf`, in the Garuda order: _garuda_, _core_, _extra_, _multilib_, _chaotic-aur_. The mirror is in `mkosi.sandbox/etc/pacman.d/mirrorlist`, with `geo.mirror.pkgbuild.com` as a second server for a package that the Garuda mirror lists but has not synced yet. mkosi ignores its `Mirror=` setting when this file exists.

`build.sh` downloads the chaotic keyring and mirrorlist into `mkosi.sandbox/` on the first run, because they are not in the Arch repositories. Git ignores them. Before it uses them, it checks their package signatures against the chaotic-aur signing key, whose fingerprint is pinned as `CHAOTIC_KEY` in `lib/chaotic.sh`. The public key itself is vendored as `ci/chaotic-key.asc`, so the build needs no keyserver.

### Local packages

Packages built locally, for example a `garuda-hooks` that is not in the repository yet, go into `mkosi.packages/` in the checkout as `*.pkg.tar.zst` files. Git ignores the directory. mkosi serves them as the repository `[mkosi]`, which `mkosi.sandbox/etc/pacman.conf` includes before all others, so they replace the repository versions, also older or equal ones.

- They only replace packages a layer installs anyway. A new package also needs an entry in `Packages=`.
- A layer whose package database lists one of them is rebuilt when the file changes, and so are the layers above it. `build.sh` logs the local packages on every build.
- The package check still compares with the repositories. Once the repository has a newer version, the layer is rebuilt on every build and gets the local package again, so remove it from `mkosi.packages/` then.

```console
$ cp ~/pkgbuilds/garuda-hooks/garuda-hooks-2.16.1-2-any.pkg.tar.zst mkosi.packages/
$ build iso mokka
```

#### Build with cpb

`build pkg` builds packages of a pkgbuilds repository with [cpb](https://gitlab.com/garuda-linux/tools/chaotic-portable-builder) into `mkosi.packages/`. It runs as the user, not in the builder container:

```console
$ build pkg build garuda-hooks calamares-garuda
$ build iso mokka
```

- The pkgbuilds repository is `--pkgbuilds <dir>`, else `$GARUDA_PKGBUILDS`, else `../pkgbuilds`. Uncommitted PKGBUILD changes are built.
- `cpb` comes from `PATH`, else from the pkgbuilds devshell. It needs a terminal and _podman_.
- cpb runs in `localhost/garuda-local-pkg-builder`: the cpb builder plus _garuda_ and _chaotic-aur_, with the keyring from `mkosi.sandbox/`.
- Each call starts with an empty cpb repository, so packages from earlier calls are not available as build dependencies. Build them in one call instead.
- `build pkg list`, `build pkg rm <pkgname>...` and `build pkg clean` manage `mkosi.packages/`.

#### Build from a local checkout

```console
$ build pkg build --src ../garuda-dr460nized garuda-dr460nized-git
```

- The source entry matching the checkout's `origin` remote is replaced by a tarball of the working tree, `.git` included. Its checksums become `SKIP`.
- The version stays the one of the PKGBUILD.
- For archives other than GitLab ones, set the extracted directory name with `--dir <name>` if the warning shows a wrong guess.

## Usage

Give `build.sh` the output and, for an ISO or a VM image, the edition:

```console
# ./build.sh distrobox
# ./build.sh oci
# ./build.sh lima
# ./build.sh iso mokka
# ./build.sh vm mokka
# ./build.sh uki
```

In the development shell, `build` runs the same in the builder container:

```console
$ build iso dr460nized
```

`build` also takes several editions, separated by commas, or `all` for every edition. It runs one build per edition, continues after a failed one and prints a summary at the end. The shared layers are built once. `--test`, `--openqa` and `--virt` need a single edition:

```console
$ build iso mokka,gnome
$ build vm all
```

Arguments after the output and the edition go to mkosi unchanged. For example, to build with another kernel:

```console
# ./build.sh lima -E KERNEL=linux-lts
```

Supported kernels have a `mkosi.images/root/mkosi.conf.d/kernel-<kernel>.conf` file. The build stops with an error for any other value.

### Options

Options go before the output name:

| Option                    | Effect                                                                                                                                                                  |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--fresh`                 | rebuilds every layer and installs all packages again                                                                                                                    |
| `--rebuild-layer <layer>` | rebuilds the layer and every layer above it, can be given more than once                                                                                                |
| `--refresh-keys`          | downloads the chaotic keyring and mirrorlist again                                                                                                                      |
| `--container`             | runs the build in the builder container                                                                                                                                 |
| `--rebuild-builder`       | builds the builder container image again (with `--container`)                                                                                                           |
| `--explain`               | prints which layers a build would reuse or rebuild and why, then stops                                                                                                  |
| `--test`, `--test=<opts>` | `build` only: tests the new image after the build, see [Testing](testing.md#from-build)                                                                                 |
| `--openqa`                | `build` only, `iso`: runs openQA on the new ISO, see [Testing](testing.md#from-build)                                                                                   |
| `--virt`, `--virt=<opts>` | `build` only, `iso` and `vm`: starts the new image as a libvirt domain, see [Testing](testing.md#libvirt)                                                               |
| `--tag`, `--tag=<name>`   | `build` only, `oci` and `distrobox`: imports the image into rootless podman and, with _sudo_, the docker daemon as `<name>`, default `localhost/garuda-<output>:latest` |
| `--notify`                | `build` only: a desktop notification with the result and the duration when the build and its tests end, also with `NOTIFY=1`. Goes first, also before `test`            |

The layers are `base`, `root`, `desktop`, `live`, `drivers` and `live-initrd`, see [Incremental builds](#incremental-builds).

`--explain` makes the same decision as a build: stamps, local packages and the package check, which syncs the repository databases. It builds and removes nothing:

```console
$ build --explain iso mokka
==> Would reuse the base layer
==> Would rebuild the root layer: 3 packages with updates (linux-garuda glibc mesa)
==> Would rebuild the desktop layer: the root layer is rebuilt
```

### Timings

Every build ends with a table of its steps, also after a failure: the keyring fetch, the package check, each mkosi image (from the `‣ [<image>]` prefix of mkosi's log lines), the post-build steps and, for an ISO, each erofs image with its compression. The erofs images are made in parallel, so their times overlap. A build stopped with Ctrl+C or `SIGTERM` prints no table. mkosi's output goes through a pipe for this, so it has no colors.

### Cleaning up

`build.sh clean` removes build files by level. Each level includes the ones before it:

| Level    | Removes                                                                                                                                      |
| -------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `old`    | images of older versions, which no link such as `garuda-mokka.iso` points to, and the `repro-check` copies                                   |
| `layers` | the layer outputs, erofs images, the OCI base blob and stamps, also of layers that no longer exist. The next build installs the layers again |
| `caches` | mkosi's incremental caches, keyring and repository metadata                                                                                  |
| `all`    | the downloaded packages, _shim_, the tools tree, `mkosi.workspace/` and the chaotic keyring and mirrorlist                                   |

It lists the paths with their sizes and asks before it removes them. `--yes` skips the question. The current images, `mkosi.cache/qemu` (the test VMs) and `mkosi.packages/` stay at every level.

```console
$ build clean layers
```

### Shell completion

`completions/` has completion for `build` and `./build.sh`: outputs, editions, options, layers and clean levels, and for `build` also `build test` and `build pkg`. `nix develop` loads the bash file. direnv passes only environment variables to the shell, not completions, so with direnv link the file once:

```console
$ ln -s "$PWD/completions/build.fish" ~/.config/fish/completions/build.fish
$ ln -s "$PWD/completions/build.bash" ~/.local/share/bash-completion/completions/build
```

The first line is for fish, the second for bash with _bash-completion_.

### Results

The results are in the `mkosi.output/` directory:

| File                                                   | Content                                                                    |
| ------------------------------------------------------ | -------------------------------------------------------------------------- |
| `garuda-distrobox/`, `garuda-oci/`                     | OCI image directories, `base` as the shared first _zstd_ layer             |
| `garuda-lima-<version>.qcow2`                          | disk image, systemd-boot with UKIs (UEFI only), Garuda btrfs layout        |
| `garuda-<edition>-<kernel>-<version>.iso`              | live ISO for UEFI, USB stick and CD, with `.sha256` and `.manifest` files  |
| `garuda-vm-<edition>-<version>.qcow2`                  | installed system of an edition for virt-manager, see [VM image](#vm-image) |
| `garuda-<kernel>-<version>.efi`, `...-eac.efi`         | generic UKIs with `.sha256` files, see [Generic UKI](#generic-uki)         |
| `garuda-<edition>.iso`, `garuda-lima.qcow2`            | links to the newest build                                                  |
| `<output>.manifest`, `garuda-<edition>.iso.manifest`   | JSON package list written by mkosi, under a name without version           |
| `<output>.spdx.json`, `garuda-<edition>.iso.spdx.json` | SPDX 2.3 SBOM of the packages, see [SBOM](#sbom)                           |
| `base/`, `root/`, `desktop/`, `live/`, `drivers/`      | the layer trees                                                            |

`<version>` is the `VERSION` environment variable, the date of the build as `YYYYMMDD` by default. An ISO build removes the older ISOs of the same edition and kernel with their `.manifest`, `.sha256` and `.spdx.json` files, so one ISO per edition stays. The raw disk image of Lima and the VM image is removed once its qcow2 exists. The qcow2 images are compressed with _zstd_, which QEMU reads from version 5.1 on.

### Image tools

The `build` command of the development shell has these commands for the built images:

| Command                                          | Effect                                                                                                                                        |
| ------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `build ls`                                       | the current images with version, age, size and the number of older versions                                                                   |
| `build which <package>`                          | the configuration lines that name the package, and its version in every current image, also when only a dependency pulls it in                |
| `build shell base\|root\|desktop [-- command]`   | a root shell or a command in a layer tree with `systemd-nspawn --ephemeral`. Changes are gone on exit. `desktop` holds the last built edition |
| `build diff <edition> [old] [new]`               | the package changes between two ISO versions, default the two newest, see [Testing#Package changes](testing.md#package-changes)               |
| `build verify <edition> [--version=<v>]`         | checks the ISO against its `.sha256` file and the Secure Boot signatures on its ESP                                                           |
| `build flash <edition> <device> [--version=<v>]` | writes the ISO to a USB stick, see below                                                                                                      |

`build flash` refuses partitions, disks with a mounted filesystem or active swap, which includes the system disk, and disks smaller than the ISO. It shows the disk, warns when it is neither removable nor on USB, and asks before it writes. `--yes` skips the question:

```console
$ build flash gnome /dev/sdb
```

After mkosi has built the layers, `build.sh` checks that every unit enabled in one of the preset files of this repository exists in the image. _systemctl preset-all_ skips unknown units without a message, so a typo or a renamed unit would otherwise leave a service off. The build stops and names the unit and the preset file.

## VM image

`./build.sh vm <edition>` builds the installed system of an edition as a qcow2 disk for virt-manager and other QEMU front ends, and as a base for tests inside it. It is the `desktop` layer of the edition, shared with its ISO build, without the `live` and `drivers` layers, on the disk layout of the Lima image (`mkosi.profiles/vm`). `lib/vm.sh` does on the image what Calamares does on an install:

- the Garuda btrfs subvolumes, `/.snapshots` for snapper, fstab, the ESP of 2 GiB at `/efi`, _systemd-boot_ with UKIs and the kernel options of the edition's `bootloader.conf`, for example the TTY colours of mokka,
- the user `garuda` with the default groups of the edition's `users.conf` and sudo through `wheel`. The password is `garuda`. A notification after the first login asks to change it, once. The password is not expired, because plasmalogin hangs on the password change of an expired one,
- locale `en_US.UTF-8`, keymap `us`, time zone UTC, hostname `garuda-<edition>`,
- `pacman-init.service` makes the pacman keyring on the first boot, which postcfg of Calamares does on installs.

The disk has a virtual size of 40 GB and stays small as a file. On every boot, _systemd-repart_ grows the root partition and its btrfs to the end of the disk (`/usr/lib/repart.d/50-root.conf`), so a disk made larger with `qemu-img resize` is used on the next boot. Create the VM in virt-manager with _Import existing disk image_ and UEFI firmware, or try it with `vm-test`, see [Testing#VM image](testing.md#vm-image). The image has no graphics drivers of the hardware detection, because the open drivers of QEMU's virtual graphics are enough. It has `garuda-hardware-profile-vm`, which the hardware detection installs on a VM, so _spice-vdagent_ (clipboard) and the QEMU guest agent run in virt-manager.

## Generic UKI

`./build.sh uki` packs the kernel of the `root` layer and its no-hostonly fallback initramfs (`/boot/initramfs-<kernel>-fallback.img`, built by _dracut-install-garuda_ with the hooks of installed systems) into two UKIs with _ukify_ (`lib/uki.sh`). The initramfs is not tied to one machine, so the UKIs boot any install, and they are the signed base for the rescue and Easy Anti-Cheat entries of installed systems. With `SB_KEY` and `SB_CERT` set, both are signed, see [Signing](#signing).

| UKI                                 | Menu title                        | Command line                                                                                                                                                             |
| ----------------------------------- | --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `garuda-<kernel>-<version>.efi`     | `<PRETTY_NAME> (generic)`         | `rw rootflags=subvol=@,x-systemd.device-timeout=0 luks.crypttab=no rd.modules_load=vfat`                                                                                 |
| `garuda-<kernel>-<version>-eac.efi` | `<PRETTY_NAME> (Easy Anti-Cheat)` | the same, plus `lockdown=integrity module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1 intel_iommu=on iommu.passthrough=0 lsm=landlock,lockdown,yama,integrity,bpf` |

Both command lines are embedded as a `.cmdline` section and covered by the signature, so under Secure Boot _systemd-stub_ ignores options from the boot entry or the menu editor. They carry no `root=`, because every install has its own root UUID. Instead, _systemd-gpt-auto-generator_ in the initramfs finds the root partition by its x86-64 root partition type on the disk of the ESP that _systemd-boot_ started from, and opens a LUKS root partition as well. Calamares gives the root partition that type with _Erase disk_, see [Installer](installer.md#installation-process). `rootflags=subvol=@` selects the root subvolume of the Garuda layout.

On an encrypted install, _systemd-gpt-auto-generator_ opens the root container as `/dev/mapper/root`, while the normal UKIs open it as `luks-<UUID>` from `rd.luks.uuid=`. The installed system therefore has to work under either name:

- `luks.crypttab=no` keeps `/etc/crypttab` from opening the container a second time. Calamares also writes `nofail` there.
- Calamares names the file systems in `/etc/fstab` by their own `UUID=`, not by the mapper path, see [Installer#Encryption](installer.md#encryption). Installs from before that change still name them `/dev/mapper/luks-…`, and the generic UKIs end in emergency mode on them.
- `x-systemd.device-timeout=0` lets the passphrase prompt wait. Without it, the root device job timed out after 90 s and the boot ended in emergency mode.

The kernel of a generic UKI rarely matches the modules of the installed kernel in `/usr/lib/modules`. After switch-root only the modules loaded from the initramfs are there, so `rd.modules_load=vfat` loads the module of the ESP. Without it, mounting `/efi` failed. Other missing modules, such as `zram`, leave the boot degraded. Tested on a LUKS install with Secure Boot on in December 2026.

The Easy Anti-Cheat UKI runs the kernel in lockdown integrity mode with signed modules only, so locally built DKMS modules do not load under it and hibernation is off. `intel_iommu=on` is ignored on AMD, where the IOMMU is on by default.

The older pair of the same kernel is removed, and `garuda-<kernel>.efi` and `garuda-<kernel>-eac.efi` link to the newest.

Installed systems get the signed UKIs from the `garuda-uki` pacman package of [pkgbuilds](https://gitlab.com/garuda-linux/pkgbuilds), which adds them to the _systemd-boot_ menu with `bootctl link`.

## Signing

With `SB_KEY` and `SB_CERT` set, `build.sh` signs the boot chain of the ISO and the generic UKI. Without them, both are built unsigned:

| Variable     | Content                                                                                                                                  |
| ------------ | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `SB_KEY`     | PEM private key file, or a `pkcs11:` URI of a YubiKey or HSM, used through the OpenSSL `pkcs11` provider                                 |
| `SB_CERT`    | PEM certificate of the key, the signing certificate                                                                                      |
| `SB_CA_CERT` | PEM certificate of the CA that issued `SB_CERT`, optional. Machines enroll this one, so the signing key rotates without a new enrollment |

```console
# SB_KEY=/path/to/signer.key SB_CERT=/path/to/signer.crt SB_CA_CERT=/path/to/ca.crt ./build.sh iso mokka
```

To make a test CA and signing key for local builds, run the commands below. In production, the CA key stays offline and only the signing key is used by the builds:

```console
$ openssl req -new -x509 -newkey rsa:4096 -nodes -days 7300 -subj "/CN=Garuda test CA/" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" -keyout ca.key -out ca.crt
$ openssl req -new -newkey rsa:4096 -nodes -subj "/CN=Garuda test signer/" -keyout signer.key -out signer.csr
$ printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=codeSigning\n' >signer.ext
$ openssl x509 -req -in signer.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 -extfile signer.ext -out signer.crt
```

A single self-signed certificate works as well, set as `SB_CERT` without `SB_CA_CERT`. It is then enrolled itself, and a new key means a new enrollment on every machine. `build.sh` stops before the build when `SB_CERT` is not issued by `SB_CA_CERT` or `SB_KEY` does not belong to `SB_CERT`.

The builder container mounts the files at their own paths. A `pkcs11:` key needs the token, so it only works for builds on the host. The `build` command of the development shell passes the variables through _sudo_. For the boot chain and the ESP layout, see [Architecture#Secure Boot](architecture.md#secure-boot).

## Incremental builds

`build.sh` reuses every layer whose inputs did not change. mkosi cannot do this itself for layers built on another layer: it turns `Incremental=` off for images with `BaseTrees=`, so only the `base` layer has a package snapshot of its own.

Each layer output therefore gets a stamp in `mkosi.output/.stamps/`: a hash of the files of the layer (with only the profile of the current edition), `mkosi.conf`, `mkosi.conf.d/`, `mkosi.local.conf`, `mkosi.sandbox/` without the downloaded chaotic keyring and mirrorlist, `mkosi.shared/`, the extra mkosi arguments, the mkosi version and the stamp of the layer below. A `KERNEL=` argument, such as the `linux-lts` of xfce, only goes into the stamp of `root`, so xfce shares `base` with the other editions. For example, after a mokka build, a dr460nized build reuses `base`, `root` and `drivers` and rebuilds only the edition layers. For each layer, from the bottom up, `build.sh` decides:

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

mkosi 27 builds every sub-image an output depends on, also when its tree exists. `build.sh` therefore hides the reused layers from mkosi: it sets `GARUDA_BUILD_<LAYER>=1` only for the layers to rebuild, for example `GARUDA_BUILD_LIVE_INITRD` for `live-initrd`. Each layer's `mkosi.conf` matches on its variable, and its `Dependencies=` are in `mkosi.conf.d/00-dependency.conf`, which matches on the variable of the layer below. The output profiles set no `Dependencies=`, so mkosi uses every layer that matched. Reused layers stay in `mkosi.output/`, where the `BaseTrees=` of the layers above find them.

> [!NOTE]
> `mkosi summary` and `mkosi build` without these variables see no layers. Pass them with `--environment`, as `scripts/lint.sh` does.

The erofs images live in `mkosi.output/.erofs/`. Their key is the layer stamp plus the erofs options, so `ISO_COMPRESSION=fast` and `max` do not share them. The image of `root`, the largest layer, is made once for all editions. The `drivers` layer is built once as well, but its image depends on the `desktop` layer and is made for each edition, see [Architecture](architecture.md). A rebuild of a layer, by any output, removes its erofs image, because a rebuild for package updates keeps the stamp.

The packed `base` layer of the OCI images lives in `mkosi.output/.oci-cache/`. Its key is the stamp of `base` plus the package list of the layer, so `build distrobox` and `build oci` pack `base` once.

Downloaded packages stay in `mkosi.cache/packages/`.

### Package updates

Before it decides on the layers, `build.sh` syncs the repository databases in the tools tree and checks each layer for packages with a newer version (`pacman -Qu` on the pacman database of the layer output). A layer with updates is rebuilt with every layer above it. The build log names the layer and the first packages:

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

- The sync goes into mkosi's own metadata cache (`mkosi.cache/<key>~main.metadata.cache`). mkosi 27 syncs the databases only when one of its incremental caches is out of date, so it would otherwise install the old versions again.
- `base` and `live-initrd` have an incremental cache of mkosi (`mkosi.cache/<key>~<layer>.cache`), which mkosi reuses as long as the configuration is the same. `build.sh` removes it when it has package updates or the layer is named with `--rebuild-layer`.
- `live-initrd` is a cpio archive without a pacman database, so the check uses its mkosi cache tree. A layer without a database to check is rebuilt.
- The sync needs the network. A build that cannot sync stops.
- The first build has no mkosi keyring yet, so it skips the check and builds every layer. The same holds for a CI job that starts without `mkosi.cache/`.

> [!NOTE]
> The check sees only versions. A package rebuilt under the same version needs `--rebuild-layer`, for example `./build.sh --rebuild-layer drivers iso mokka`. The driver packages that the `drivers` layer downloads into its local repository instead of installing them are checked by their file names: a newer version in the repositories rebuilds the layer.

## Compression

The `ISO_COMPRESSION` environment variable sets the compression of the erofs layer images:

| Value            | Compression                   | Use                                                   |
| ---------------- | ----------------------------- | ----------------------------------------------------- |
| `fast` (default) | lz4                           | local builds, quick to make                           |
| `balanced`       | zstd level 3, 64 KiB clusters | the continuous integration, see [CI#Jobs](ci.md#jobs) |
| `max`            | zstd level 19, 1 MiB clusters | releases                                              |

`max` makes the smallest ISO and takes much longer to build. All three read fast in the live session. On the 3 GB `/usr` of the `root` layer (November 2026), lz4 took 1.6 s for 1827 MiB, zstd level 3 took 3.6 s for 1510 MiB, and levels 6 and 9 saved only 2 % more at three to five times the time. Level 19 with 1 MiB clusters took 287 s for 1346 MiB, level 22 gave the same size. `max` has no deduplication, fragments or tail packing: with these options _mkfs.erofs_ 1.9.4 compresses on one thread and wrote under 100 MiB in 15 minutes. To build a release-size ISO locally:

```console
# ISO_COMPRESSION=max ./build.sh iso mokka
```

The `build` command of the development shell passes `VERSION` and `ISO_COMPRESSION` through _sudo_, so `ISO_COMPRESSION=max build iso mokka` works as well.

## Reproducible builds

Every timestamp in the images is `SOURCE_DATE_EPOCH`, by default the time of the last Git commit. mkosi clamps the file times of the layers and of the live initrd to it, and `build.sh` uses it for the erofs images (file times and a UUID derived from the layer name), the FAT image of the EFI boot loader and the file dates and volume dates of the ISO. As a result, the ISO assembly gives the same bytes for the same layers. Set `SOURCE_DATE_EPOCH` in the environment of `build.sh` to use another time. The `build` command of the development shell does not pass it on, because the Nix shell sets it to `315532800` (1980).

> [!NOTE]
> Reused layers keep the time of the build that made them. For an ISO that a second, independent build reproduces, build with `--fresh` from a clean commit. `repro-check` builds twice and compares the results, see [Testing#Reproducibility](testing.md#reproducibility).

The first `repro-check` runs in November 2026 found the generic UKIs and the `drivers` layer identical after the fixes below, and these sources of differences in the layers:

| File                                         | Cause                                                           | Fix                                                                                                                                                                                                        |
| -------------------------------------------- | --------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `/var/cache/ldconfig/aux-cache`              | inode numbers and ctimes of the build                           | `RemoveFiles=` in every image that installs packages. A postinstall script is too early, because later packages of the same output write the file again                                                    |
| `/etc/garuda/garuda-config-agent/configs.db` | the _garuda-config-agent_ hook writes Python sets in hash order | `PYTHONHASHSEED=0` (`Environment=` and `PassEnvironment=` in `mkosi.conf`) fixes `base`. In `root` and `live` the `existing_files` list stays unordered until the sorted _garuda-config-agent_ is released |
| `/opt/ght/gnupg/`                            | `pacman-key --init` made a new master key on every build        | a temporary keyring, `SigLevel = Never` for the driver repository                                                                                                                                          |
| `/opt/ght/pkg/ght.{db,files}.tar.gz`         | _repo-add_ stamps the build time on the entries                 | repacked with sorted entries and `SOURCE_DATE_EPOCH`                                                                                                                                                       |

## SBOM

`scripts/sbom.py` (`sbom` in the development shell) turns a package manifest into an SPDX 2.3 software bill of materials. `build.sh` writes one next to every manifest. Each pacman package becomes an SPDX package with a package URL, for example `pkg:alpm/garuda/acl@2.4.0-1?arch=x86_64`. The namespace is `garuda` for every package, because the manifest does not name the repository a package came from. License fields are `NOASSERTION`, because the manifest does not carry them. To write one for any manifest:

```console
$ sbom mkosi.output/garuda-lima.manifest garuda-lima 20261107 >garuda-lima.spdx.json
```

## Tools tree

mkosi builds a tree of Arch Linux tools in `mkosi.tools/` (`ToolsTree=` in `mkosi.conf`) and runs its own work with the tools from it: _pacman_, _systemd-repart_ and the file system tools. `build.sh` runs its steps after mkosi in the same tree, through `mkosi sandbox`: the Lima disk, the ISO assembly, the checks and the SBOM. Both therefore use the same tool versions, on every host.

The tree comes from the Arch Linux archive at the date in `ToolsTreeSnapshot=`, so tool versions only change when this date changes. Extra tools for `build.sh` are in `ToolsTreePackages=`. mkosi 27 rebuilds the tree only for `mkosi build` or with `--force`, so the package check runs `mkosi --force sandbox`, which rebuilds a missing or outdated tree before the check.

> [!NOTE]
> Bump `ToolsTreeSnapshot=` now and then. The _archlinux-keyring_ in the tree only knows the packager keys of its date, and packages signed by a newer key fail their signature check.

mkosi builds the tools tree with the _pacman_ of the host, so the host must be Arch-based or the builder container.

## Builder container

The `--container` option builds the `ci/Containerfile` image with _podman_ if it is missing, and runs `build.sh` inside it, privileged and with the repository and `/dev` mounted. It is the same environment as the continuous integration:

```console
# ./build.sh --container iso mokka
```

The image carries the SHA-256 hash of the `ci/Containerfile` it was built from as the label `org.garudalinux.image-builder.containerfile`. When the file has changed since, for example after a `git pull`, the `BUILDER_UPDATE` environment variable decides what happens before the build:

| Value           | Effect                                                                      |
| --------------- | --------------------------------------------------------------------------- |
| `ask` (default) | asks whether to rebuild the image, without a terminal it warns and keeps it |
| `yes`           | rebuilds the image without asking                                           |
| `no`            | keeps the image without checking                                            |

An image from before the label counts as changed. `--rebuild-builder` always rebuilds. The `build` command of the development shell passes `BUILDER_UPDATE` through _sudo_.

> [!NOTE]
> On NixOS, mkosi cannot use the host tools. It looks for them in `/usr/bin`, and the NixOS _pacman-key_ only reads keyrings from its own store path.

## See also

- [Testing](testing.md)
- [Troubleshooting](troubleshooting.md)
- `mkosi(1)`: [mkosi documentation](https://github.com/systemd/mkosi/blob/main/mkosi/resources/man/mkosi.1.md)
