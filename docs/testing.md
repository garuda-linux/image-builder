# Testing

Test commands are in the development shell. CI runs `boot-check` before publishing. Run the others by hand.

| Output              | Test                                | Checks                                                                                                            |
| ------------------- | ----------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| any                 | `lint`                              | pre-commit hooks, _shellcheck_, _shfmt_, _ruff_, _yamllint_, _hadolint_, mkosi config of every output and edition |
| distrobox           | `boot-check`, `distrobox-test`      | boot, box creation, Garuda packages, sudo, systemd, keyring, _garuda-update_                                      |
| oci                 | `oci-test`                          | os-release, keyring, pacman, _garuda-update_ in a container without systemd                                       |
| Lima                | `boot-check` on `root`, `lima-test` | boot, SSH, btrfs layout, systemd-boot and UKI, keyring, pacman, _garuda-update_                                   |
| ISO                 | `iso-test`                          | boot with UEFI from a virtio disk or CD, live desktop, installation, installed system                             |
| VM image            | `vm-test`                           | boot with UEFI and a TPM, first login with password change, desktop                                               |
| ISO, UKI, distrobox | `repro-check`                       | two fresh builds give the same bytes                                                                              |

## From build

```console
$ build test iso gnome
$ build test iso gnome --openqa
$ build --test iso gnome
$ build --test=cdrom,ram=8G iso gnome
$ build --openqa iso gnome
```

| Command                                   | Runs                                                                      |
| ----------------------------------------- | ------------------------------------------------------------------------- |
| `build test iso <edition> [options]`      | `iso-test <edition> [options]`                                            |
| `build test iso <edition> --openqa [iso]` | `run-local.sh <edition> [iso]` of the openQA tests, see [openQA](#openqa) |
| `build test vm <edition> [options]`       | `vm-test <edition> [options]`                                             |
| `build test lima [options]`               | `boot-check mkosi.output/root`, then `lima-test [options]`                |
| `build test distrobox [box name]`         | `boot-check mkosi.output/garuda-distrobox`, then `distrobox-test`         |
| `build test oci`                          | `oci-test`                                                                |

- Tests run as the user, outside the builder container. Only `boot-check` uses _sudo_.
- `--test=<opt>,...` passes options to `iso-test`, `vm-test` or `lima-test`, without the leading `--`.
- `--openqa` is for ISOs only and excludes `--test`. The UKI has no test.
- `--explain` skips the tests, `--virt` and `--tag`.
- `--version=<YYYYMMDD>` of `iso-test`, `vm-test` and `build virt` boots an older image, see `build ls`. An ISO build removes older ISOs. Older VM images stay until `build clean old`.
- `build --notify test ...` notifies when done, see [Building#Options](building.md#options).
- `build journal iso|vm|virt [domain] [journalctl options]` reads the last guest journal.

Variables, also in `.env.local` (see [Building#Local settings](building.md#local-settings)):

- `EDITION`: default edition of `build test`, `build virt`, `iso-test`, `vm-test` and `repro-check`.
- `OPENQA_DISTRI`: openQA tests checkout, default `../openqa-distri`. `run-local.sh` also reads `SCENARIO` and `ISOTOVIDEO_IMAGE`.
- `TEST_RAM`: default RAM of `iso-test`, `vm-test` and `build virt`. `--ram=` wins.
- `TEST_CPUS`: CPU count of the same tools, default 4.
- `TEST_GL`: 3D acceleration of the libvirt VMs. `auto` (default) turns it on when the host has a DRM render node. `1` forces it on, `0` turns it off. It needs a QEMU with OpenGL display support and virglrenderer.
- `TEST_RENDERNODE`: GPU render node for `TEST_GL`, for example `/dev/dri/renderD129`. Only needed on multi-GPU hosts.

## Configuration check

`lint` also runs `mkosi summary` for every output and edition, without building. CI runs it before every build. To check one edition:

```console
$ mkosi --profile iso --profile <edition> \
    --environment=GARUDA_BUILD_BASE=1 --environment=GARUDA_BUILD_ROOT=1 \
    --environment=GARUDA_BUILD_DESKTOP=1 --environment=GARUDA_BUILD_LIVE=1 \
    --environment=GARUDA_BUILD_DRIVERS=1 --environment=GARUDA_BUILD_LIVE_INITRD=1 \
    summary >/dev/null
```

The `GARUDA_BUILD_<LAYER>` variables select the layers, see [Building](building.md). No output means success.

## Boot check

`boot-check` boots an OCI image directory or a layer tree with _systemd-nspawn_:

```console
$ boot-check mkosi.output/garuda-distrobox
$ boot-check mkosi.output/root
```

It passes when systemd reaches `running` with no failed unit and answers on D-Bus, and the image ships no machine ID and no pacman keyring. Layer trees stay unchanged (`--volatile=overlay`). Test `desktop` and `live` with `iso-test` instead.

## distrobox

`distrobox-test` creates and checks a box `garuda-test`.

```console
$ distrobox-test
```

## oci

`oci-test` checks `mkosi.output/garuda-oci` as `localhost/garuda-oci:test`.

```console
$ oci-test
```

## Lima

`lima-test` checks a VM from `mkosi.output/garuda-lima.qcow2`.

```console
$ lima-test
```

`--keep` leaves the VM running for `limactl shell <instance>`. `lima-test` prints `<instance>`.

`lima/garuda.yaml` has `images: []`. To start a VM by hand, pass the image:

```console
$ limactl start --name=garuda \
    --set ".images = [{\"location\": \"$PWD/mkosi.output/garuda-lima.qcow2\", \"arch\": \"x86_64\"}]" \
    lima/garuda.yaml
```

## Live ISO

`iso-test` boots an ISO with _systemd-vmspawn_, UEFI without Secure Boot and a virtual TPM. The ISO stays unchanged.

```console
$ iso-test dr460nized
```

- Overlay: `mkosi.cache/qemu/iso-test-live.qcow2`.
- Install disk (30 GB): `mkosi.cache/qemu/iso-test-disk.qcow2`, TPM state in `mkosi.cache/qemu/iso-test-tpm/`.
- Journal from the initrd on: `mkosi.cache/qemu/iso-test-journal/`.

```console
$ journalctl --directory=mkosi.cache/qemu/iso-test-journal -b -u garuda-live-mount.service
$ build journal iso -b -u garuda-live-mount.service
```

- `--keep` reuses the live overlay and firmware variables of the last run.
- `--serial` puts the console in the terminal.

Boot as CD drive instead of virtio disk. USB sticks are only tested by openQA:

```console
$ iso-test --cdrom
```

Install with Calamares to a disk, then boot it without the ISO. Delete the disk for an empty disk and a fresh TPM:

```console
$ iso-test --disk
$ iso-test --boot-disk
```

The VM has 6 GB of RAM. `copytoram=y` copies only with 2 GiB to spare, so a `fast` build needs more:

```console
$ iso-test --ram=12G
```

A signed ISO, see [Building#Signing](building.md#signing), boots with Secure Boot on. An unsigned ISO stops `iso-test`.

```console
$ iso-test --secure-boot
```

Check on the live system:

- The desktop starts with the live user logged in.
- Calamares starts. Its log is `~/.cache/calamares/session.log`.
- On Plasma editions, `/var/lib/plasmalogin/.config` belongs to `plasmalogin`.

Check on the installed system:

- systemd-boot, the display manager and the desktop start.
- _pacman_ works.
- `/usr/lib/garuda/garuda-release` names the right edition.

## VM image

`vm-test` boots `mkosi.output/garuda-vm-<edition>.qcow2` like `iso-test`. Its UKIs are unsigned, so no Secure Boot.

```console
$ vm-test dr460nized
```

- Overlay: `mkosi.cache/qemu/vm-test-<edition>.qcow2`. Journal: `mkosi.cache/qemu/vm-test-journal/`.
- `--keep` also reuses the TPM. `--serial` works as in `iso-test`.
- `--ssh` lets root log in over vsock with your SSH key. `vm-test` prints the `ssh` command.

```console
$ vm-test dr460nized --ssh
```

Check on the first boot:

- systemd-boot starts the UKI and the login screen appears.
- Login as `garuda` / `garuda` starts the desktop and asks once to change the password.
- `df -h /` shows about 40 GB.
- _pacman_ works.
- `/usr/lib/garuda/garuda-release` names the edition. `hostnamectl` shows `garuda-<edition>`.

## libvirt

`build virt` boots the ISO or VM image as a libvirt domain on `VIRT_URI`, default `qemu:///system`, or on your user session with `--session`. Control it with _virt-manager_ or `virsh`.

```console
$ build virt iso gnome
$ build virt vm dr460nized --open --attach
$ build --virt iso gnome
$ build --virt=open,attach,ram=8G vm dr460nized
$ build virt list
$ build virt rm garuda-iso-gnome
$ build virt rm --all
```

- Each run replaces `garuda-<iso|vm>-<edition>`. `--new[=<name>]` defines another domain.
- `--open` opens the console in _virt-manager_.
- `--session` uses `qemu:///session`, also for `list` and `rm`. `build` runs as root, so start session domains as your own user: `bash scripts/virt.sh vm <edition> --session`.
- `--attach` follows the guest journal into `~/.local/state/garuda-libvirt/<domain>/` and shuts down on Ctrl+C.
- `--disk` adds an empty 30G install disk to an ISO domain.
- `--secure-boot` uses the Microsoft keys. _shim_ starts _MokManager_ for enrollment.
- `build virt rm` also removes NVRAM, TPM, volumes and journal.
- `--virt=<opt>,...` takes options without the leading `--`.
- With `--test`, the domain starts first.
- Pool `VIRT_POOL` and network `VIRT_NETWORK` default to `default`. The network must be active.
- `qemu:///session` has no libvirt networks. Without `VIRT_NETWORK`, the guest gets user networking: NAT out, no address the host can reach. `VIRT_NET_BACKEND=passt|qemu` picks the backend, by default _passt_ if installed, otherwise QEMU.
- The pools of `qemu:///session` differ from the system ones (`virsh -c qemu:///session pool-list`), set `VIRT_POOL` to one of them.
- `--share=<path>`, `VIRT_SHARE` or by default `~/.local/share/garuda-libvirt/share` appears in the guest as `/mnt/garuda-share`, owned by the guest user. The folder is created if missing and must be writable by your user. Files stay owned by your user on the host.
- The `VIRT_*` variables persist when set in the local environment file, see [Building](building.md).

| Task        | Command (`virsh -c qemu:///system …`)                                                     |
| ----------- | ----------------------------------------------------------------------------------------- |
| screenshot  | `screenshot <domain> out.ppm`                                                             |
| keys        | `send-key <domain> KEY_LEFTALT KEY_F2`                                                    |
| pointer     | `qemu-monitor-command <domain> '{"execute":"input-send-event",…}'` (USB tablet, absolute) |
| guest shell | `qemu-agent-command <domain> '{"execute":"guest-exec",…}'`                                |
| IP address  | `domifaddr <domain> --source agent`                                                       |

## openQA

- The [openQA](https://open.qa) tests are in _os-autoinst-distri-garuda_. CI gates ISO publishing on them, see [Continuous integration#openQA](ci.md#openqa).
- One job tests the _systemd-boot_ menu, the live session, an unattended install on an empty 40 GB disk, and the installed system.
- `run-local.sh` of the test repository runs them locally. `webui-local.sh` opens the needle editor.

`garuda.openqa` on the kernel command line starts `garuda-openqa.service`:

- a root shell on `hvc0` with the prompt `# ` and 2048 columns, and on tty9
- `garuda-openqa: ready (<state>)` on the serial port when the boot is done
- Calamares opaque on translucent Kvantum themes

## Package changes

`manifest-diff` lists added, removed and updated packages between two manifests:

```console
$ manifest-diff mkosi.output/garuda-distrobox.manifest mkosi.output/garuda-lima.manifest
...
removed  btrfsmaintenance 0.5.2-3
added    cloud-init 26.2-1
...
```

- `build diff <edition> [old] [new]` compares two ISO versions, default the two newest.
- CI writes the list as the `.manifest.changes` artifact, see [Continuous integration#Jobs](ci.md#jobs).

## Reproducibility

`repro-check` builds the ISO, the generic UKIs and the distrobox image twice with `--fresh` and compares them by sha256.

```console
$ repro-check dr460nized
```

- Both runs share `VERSION` and `SOURCE_DATE_EPOCH`, see [Building#Reproducible builds](building.md#reproducible-builds).
- Layers are compared as erofs images, verity hash trees and root hashes.

Copies are in `mkosi.cache/repro/a/` and `mkosi.cache/repro/b/`. With _diffoscope_ installed, reports go to `mkosi.cache/repro/diffoscope/`. To compare one file:

```console
$ nix run nixpkgs#diffoscope -- mkosi.cache/repro/a/<file> mkosi.cache/repro/b/<file>
```

## See also

- [Building](building.md)
- [Troubleshooting](troubleshooting.md)
- `systemd-nspawn(1)`: [systemd-nspawn manual](https://www.freedesktop.org/software/systemd/man/latest/systemd-nspawn.html)
