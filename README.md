# image-builder

Builds Garuda Linux images with [mkosi](https://github.com/systemd/mkosi):

- distrobox container image
- minimal OCI image for podman and docker
- Lima VM disk image
- edition live ISOs

It keeps the [iso-profiles](https://gitlab.com/garuda-linux/tools/iso-profiles) layout of shared and edition-specific parts as mkosi layers and profiles.

## Installation

Enter the Nix development shell with `nix develop`, or allow `.envrc` with [direnv](https://direnv.net/). Without Nix, see [Building#Installation](docs/building.md#installation).

## Usage

```console
$ build distrobox
$ distrobox-test
$ build iso mokka
$ iso-test mokka
```

`build` runs `build.sh` as root in the builder container from `ci/Containerfile`. On an Arch-based host with mkosi 27 or later, run it directly:

```console
# ./build.sh lima
```

Output goes to `mkosi.output/`.

## Documentation

| Page                                       | Content                                                   |
| ------------------------------------------ | --------------------------------------------------------- |
| [Common tasks](docs/common-tasks.md)       | change packages, services and files, override per edition |
| [Architecture](docs/architecture.md)       | layers, outputs, live ISO boot, pacman keyring            |
| [Building](docs/building.md)               | build options, incremental builds, local settings         |
| [Testing](docs/testing.md)                 | boot check, distrobox, Lima and ISO tests                 |
| [Editions](docs/editions.md)               | edition files, adding an edition                          |
| [Installer](docs/installer.md)             | Calamares configuration                                   |
| [Continuous integration](docs/ci.md)       | jobs, triggers, publishing, signing, project setup        |
| [Troubleshooting](docs/troubleshooting.md) | known problems and their solutions                        |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).

## License

`GPL-3.0-or-later`, see [LICENSE](LICENSE).

## See also

- [mkosi documentation](https://github.com/systemd/mkosi/blob/main/mkosi/resources/man/mkosi.1.md)
- [KDE Linux](https://invent.kde.org/kde-linux/kde-linux): mkosi layout reference
- [archiso](https://gitlab.archlinux.org/archlinux/archiso): hybrid ISO reference
- [nspawn/mkosi-definitions](https://github.com/nspawn/mkosi-definitions): boot check, keyring, manifest and signing
- [garuda-tools](https://gitlab.com/garuda-linux/tools/garuda-tools)
