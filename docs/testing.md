# Testing

Each output has a test command in the development shell. The continuous integration runs `boot-check` before it publishes an image. The other tests are run by hand after a change.

The tests per output:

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

`build test` tests the built image of an output. `--test` before the output tests it after the build:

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

- The tests run as the user, outside the builder container. Only `boot-check` uses _sudo_.
- `--test=<opt>,...` passes options to `iso-test`, `vm-test` or `lima-test`, without the leading `--`.
- `--openqa` is for ISOs only and does not go together with `--test`. The UKI has no test.
- `--explain` skips the tests, `--virt` and `--tag`, because it builds no image.
- `EDITION`: the default edition of `build test`, `build virt`, `iso-test`, `vm-test` and `repro-check`. Without it, they need the edition as an argument.
- `OPENQA_DISTRI`: the openQA tests checkout, default `../openqa-distri`. `run-local.sh` also reads `SCENARIO` and `ISOTOVIDEO_IMAGE`.
- `TEST_RAM`: default RAM of `iso-test`, `vm-test` and `build virt`. `--ram=` wins.
- `TEST_CPUS`: CPU count of `iso-test`, `vm-test` and `build virt`, default 4.
- `TEST_GL`: 3D acceleration of the libvirt VMs (virtio GPU with virgl and Spice OpenGL). `auto` by default, which turns it on when the host has a DRM render node (`/dev/dri/renderD*`). `1` forces it on, `0` uses plain virtio and Spice. It needs a QEMU with OpenGL display support and virglrenderer.
- `TEST_RENDERNODE`: GPU render node for `TEST_GL`, for example `/dev/dri/renderD129`. Only needed on multi-GPU hosts, otherwise libvirt picks one.
- `--version=<YYYYMMDD>` of `iso-test`, `vm-test` and `build virt` boots an older image, see `build ls`. An ISO build removes the older ISOs of its edition and kernel, older VM images stay until `build clean old`.
- `build --notify test ...` sends a desktop notification when the test ends, see [Building#Options](building.md#options).
- `build journal iso|vm|virt [domain] [journalctl options]` reads the guest journal of the last `iso-test` or `vm-test` run, or of a libvirt domain started with `--attach`.
- These variables can go into `.env.local`, see [Building#Local settings](building.md#local-settings).

## Configuration check

`lint` runs the pre-commit hooks, _shellcheck_ and _shfmt_ on all shell scripts, _ruff_ on the Python scripts, _yamllint_ on the YAML files, _hadolint_ on the two Containerfiles, and `mkosi summary` for every output and every edition. The mkosi check parses the configuration without building anything. The continuous integration runs `lint` before every build. To check the configuration of one edition only:

```console
$ mkosi --profile iso --profile <edition> \
    --environment=GARUDA_BUILD_BASE=1 --environment=GARUDA_BUILD_ROOT=1 \
    --environment=GARUDA_BUILD_DESKTOP=1 --environment=GARUDA_BUILD_LIVE=1 \
    --environment=GARUDA_BUILD_DRIVERS=1 --environment=GARUDA_BUILD_LIVE_INITRD=1 \
    summary >/dev/null
```

where `<edition>` is the edition name, for example `dr460nized`. The `GARUDA_BUILD_<LAYER>` variables select the layers, as `build.sh` does, see [Building](building.md). Without them, the summary shows no layers. The command prints nothing on success.

## Boot check

`boot-check` boots an OCI image directory or a layer tree with _systemd-nspawn_. It passes when:

- systemd reaches the `running` state with no failed unit,
- systemd answers on D-Bus,
- the image ships no machine ID and no pacman keyring.

```console
$ boot-check mkosi.output/garuda-distrobox
$ boot-check mkosi.output/root
```

The script runs itself with _sudo_. A layer tree is booted with `--volatile=overlay` and stays unchanged. The check needs no systemd on the host, so it also runs in the container of the continuous integration. A check unit inside the machine writes the result to a directory shared with the host, then powers the machine off.

The `desktop` and `live` trees are not boot-checked. Display managers and the hardware detection fail in a container, so these trees would never reach `running`. Test them with `iso-test`.

## distrobox

`distrobox-test` copies the image into podman, creates a box called `garuda-test` with `--init`, and checks it:

```console
$ distrobox-test
```

The first start of the box shows the output of the distrobox setup, where most problems appear. On failure, the last lines of the container log follow. The last check runs `garuda-update --noconfirm`, which must succeed.

## oci

`oci-test` copies `mkosi.output/garuda-oci` into podman as `localhost/garuda-oci:test` and runs each check in a new container without systemd, as `podman run` and `docker run` start it: os-release, the shipped pacman keyring, a repository sync and `garuda-update --noconfirm`:

```console
$ oci-test
```

## Lima

`lima-test` starts a Lima VM from `mkosi.output/garuda-lima.qcow2` and checks SSH, the `@` subvolume, that _systemd-boot_ booted the kernel from a UKI, the pacman keyring that `pacman-init.service` made on the first boot, a repository sync with _pacman_ and `garuda-update --noconfirm`:

```console
$ lima-test
```

`--keep` leaves the VM running for a closer look with `limactl shell <instance>`, where `<instance>` is the VM name that `lima-test` prints.

The VM template `lima/garuda.yaml` has `images: []` and does not pass `limactl validate` on its own. `lima-test` fills in the image with `--set`. To start a VM by hand, give the image the same way:

```console
$ limactl start --name=garuda \
    --set ".images = [{\"location\": \"$PWD/mkosi.output/garuda-lima.qcow2\", \"arch\": \"x86_64\"}]" \
    lima/garuda.yaml
```

## Live ISO

`iso-test` boots an ISO with _systemd-vmspawn_ in a window, with UEFI without Secure Boot and a virtual TPM (_swtpm_). The VM writes to an overlay, `mkosi.cache/qemu/iso-test-live.qcow2`, so the ISO stays unchanged. `build.sh` makes `mkosi.cache/qemu/` for the owner of the checkout, because `mkosi.cache` belongs to root and the test tools run as the user. Without an edition, `iso-test` boots `EDITION`. The examples below use that:

```console
$ iso-test dr460nized
```

The journal of the VM goes to `mkosi.cache/qemu/iso-test-journal/`, from the initrd on. Firmware and _systemd-boot_ output is not in it:

```console
$ journalctl --directory=mkosi.cache/qemu/iso-test-journal -b -u garuda-live-mount.service
$ build journal iso -b -u garuda-live-mount.service
```

`--keep` boots the live overlay and the firmware variables of the last run again. `--serial` puts the console in the terminal instead of a window, for example over SSH.

The ISO boots in two ways, both with UEFI: as a virtio disk, the default, and as a CD drive with `--cdrom`. The firmware finds the same ESP as GPT partition 1 or through the El Torito boot catalog. On a CD drive, the initrd reads the partitions through a loop device. _systemd-vmspawn_ has no USB disk, so the USB stick path is left to openQA:

```console
$ iso-test --cdrom
```

To test an installation, add a disk, install with Calamares, then boot the installed system without the ISO:

```console
$ iso-test --disk
$ iso-test --boot-disk
```

The disk is `mkosi.cache/qemu/iso-test-disk.qcow2` (30 GB). Its TPM state, `mkosi.cache/qemu/iso-test-tpm/`, stays with it, so a TPM enrollment by the installer still works with `--boot-disk`. Delete the disk to start from an empty disk and a fresh TPM.

The VM has 6 GB of RAM. The `copytoram=y` boot option only copies the layer files when they fit with 2 GiB to spare, otherwise it boots from the medium. To test it with a `fast` build, give the VM more RAM:

```console
$ iso-test --ram=12G
```

A signed ISO, see [Building#Signing](building.md#signing), boots with Secure Boot on with `--secure-boot`:

```console
$ iso-test --secure-boot
```

The firmware variables then hold a generated platform key, the Microsoft KEK and db certificates, as on a PC, and the enrollment certificate of the ISO in the MokList of _shim_. `iso-test` takes the certificate from `EFI/garuda/garuda-secureboot.cer` on the ESP of the ISO, so it always matches the signature. _shim_ therefore starts _systemd-boot_ directly, without _MokManager_. The variables are made with _virt-fw-vars_ on every run. An unsigned ISO has no certificate, and `iso-test` stops.

Check on the live system:

- The desktop starts and the live user is logged in.
- Calamares starts. Its log is in `~/.cache/calamares/session.log`.
- On Plasma editions, `/var/lib/plasmalogin/.config` belongs to the `plasmalogin` user.

Check on the installed system:

- systemd-boot, the display manager and the desktop start.
- _pacman_ works, which needs the keyring that Calamares made.
- `/usr/lib/garuda/garuda-release` names the right edition.

## VM image

`vm-test` boots the VM image of an edition, `mkosi.output/garuda-vm-<edition>.qcow2`, with _systemd-vmspawn_ in a window, with UEFI without Secure Boot and a virtual TPM. The UKIs of the image are built on it and unsigned, so it does not boot with Secure Boot on. Without an edition, `vm-test` boots `EDITION`:

```console
$ vm-test dr460nized
```

The VM writes to an overlay, `mkosi.cache/qemu/vm-test-<edition>.qcow2`, on top of the built image, so the image stays unchanged and every run starts like a fresh download. `--keep` boots the overlay, firmware variables and TPM of the last run again, for example to check a system after its first login. The journal of the VM goes to `mkosi.cache/qemu/vm-test-journal/`. Read it with `build journal vm`. `--serial` puts the console in the terminal instead of a window.

`--ssh` lets root log in over vsock with your SSH key, the first one of `ssh-add -L` or `~/.ssh/id_*.pub`. The key goes in as the credential `ssh.authorized_keys.root`, and _systemd-ssh-generator_ in the guest binds _sshd_ to vsock. `vm-test` prints the `ssh` command with `systemd-ssh-proxy`, no port and no network setup needed:

```console
$ vm-test dr460nized --ssh
```

Check on the first boot:

- systemd-boot starts the UKI, the display manager shows the login screen.
- The login as `garuda` with the password `garuda` starts the desktop, and a notification asks to change the password. It shows once: the next login has none.
- `df -h /` shows about 40 GB: _systemd-repart_ grew the root partition to the disk.
- _pacman_ works, with the keyring that `pacman-init.service` made.
- `/usr/lib/garuda/garuda-release` names the edition, `hostnamectl` shows `garuda-<edition>`.

## libvirt

`build virt` boots the ISO or VM image of an edition as a libvirt domain on `qemu:///system`, or on your user session with `--session`. Unlike `iso-test` and `vm-test`, the domain stays in libvirt, opens in _virt-manager_ and can be controlled with `virsh`:

```console
$ build virt iso gnome
$ build virt vm dr460nized --open --attach
$ build --virt iso gnome
$ build --virt=open,attach,ram=8G vm dr460nized
$ build virt list
$ build virt rm garuda-iso-gnome
$ build virt rm --all
```

- `garuda-<iso|vm>-<edition>` is replaced on every run. `--new[=<name>]` defines another domain.
- `--open` opens the console of the domain in _virt-manager_.
- `--session` uses your user session `qemu:///session` instead of `qemu:///system`, also for `list` and `rm`. The domain gets user-mode networking, so it needs no libvirt network and works behind a VPN firewall. `build` runs as root, so start session domains as your own user: `bash scripts/virt.sh vm <edition> --session`, or set `VIRT_URI=qemu:///session`.
- `--attach` follows the guest journal and shuts the domain down on Ctrl+C. journald sends it over vsock (credential `journal.forward_to_socket`) to `systemd-journal-remote`, which keeps it in `~/.local/state/garuda-libvirt/<domain>/`.
- `--disk` adds an empty 30G install disk to an ISO domain, `--ram=` sets the memory, `--version=` starts an older image.
- `--secure-boot` turns Secure Boot on for an ISO domain, with the Microsoft keys enrolled by the firmware (feature `enrolled-keys`). The ISO certificate is not in the MokList, so _shim_ starts _MokManager_ for the enrollment, as on a PC on the first boot.
- `build virt list` shows the `garuda-*` domains with their state. `build virt rm <domain>...` removes domains with NVRAM, TPM, volumes and journal, `--all` every `garuda-*` domain. The share stays.
- `--virt` before the output starts the domain after the build. `--virt=<opt>,...` takes the options without the leading `--`, for example `open,ram=8G`. With `--test`, the domain starts first.
- The domain writes to an overlay volume in the pool `VIRT_POOL`, network `VIRT_NETWORK` (both `default`, the network has to be active). `VIRT_URI` sets the connection, default `qemu:///system`. With `--session` there is no network to activate, and `VIRT_NETWORK` is only used when you set it.
- The clipboard goes through SPICE and `spice-vdagent`. The share `~/.local/share/garuda-libvirt/share` appears in the guest as `/mnt/garuda-share`, owned by the guest user: files can be created, edited and dragged in without sudo and stay owned by your user on the host. The credential `fstab.extra` mounts it at boot, plain first and then idmapped (`X-mount.idmap`) on top.

| Task        | Command (`virsh -c qemu:///system …`)                                                     |
| ----------- | ----------------------------------------------------------------------------------------- |
| screenshot  | `screenshot <domain> out.ppm`                                                             |
| keys        | `send-key <domain> KEY_LEFTALT KEY_F2`                                                    |
| pointer     | `qemu-monitor-command <domain> '{"execute":"input-send-event",…}'` (USB tablet, absolute) |
| guest shell | `qemu-agent-command <domain> '{"execute":"guest-exec",…}'`                                |
| IP address  | `domifaddr <domain> --source agent`                                                       |

## openQA

The [openQA](https://open.qa) tests live in their own repository, _os-autoinst-distri-garuda_. The continuous integration runs them on the build host, with a worker of its own for the openQA instance on aerialis, as the gate before an ISO is published. Locally they run with `isotovideo` alone through `run-local.sh` of the test repository. In one job, they test the live ISO (the _systemd-boot_ menu, the boot into the live session and checks inside it), an unattended installation with Calamares on an empty 40 GB disk, and the installed system after a reboot from the disk. For the installation, the test turns the Calamares configuration of the ISO into an unattended one, see the README of the test repository.

The live ISO has an openQA mode for them. `garuda.openqa` on the kernel command line, which the test types into the _systemd-boot_ editor, starts `garuda-openqa.service`:

- a root shell runs on the virtio console `hvc0`, the `root-virtio-terminal` of os-autoinst, with the plain prompt `# ` and 2048 columns, so the test sends commands over that port and reads their output and exit status there, at once and independent of the keyboard layout. root is also logged in on tty9, which leaves tty2 to the GDM session of the live user,
- `garuda-openqa: ready (<state>)` goes to the serial port once the boot is done, where `<state>` is the state of systemd.
- Calamares is opaque: `openqa-mode` adds it to the `opaque=` list of the Kvantum themes of the live user. Themes with `translucent_windows` (_Sweet_ on Hyprland) otherwise let the wallpaper through, which _wpaperd_ changes, and the Calamares needles would not match.

The _systemd-boot_ menu itself needs no openQA mode: OVMF mirrors the firmware console to the serial port, where the test finds the menu entries. A normal boot never starts the service. For the continuous integration, see [Continuous integration#openQA](ci.md#openqa). To create needles, `webui-local.sh` of the test repository runs the tests in a local openQA web UI with its needle editor.

## Package changes

`manifest-diff` compares the package manifests of two builds and lists the added, removed and updated packages:

```console
$ manifest-diff mkosi.output/garuda-distrobox.manifest mkosi.output/garuda-lima.manifest
...
removed  btrfsmaintenance 0.5.2-3
added    cloud-init 26.2-1
...
```

`build diff <edition> [old] [new]` does the same for two ISO versions of an edition, default the two newest. Locally there are seldom two: an ISO build removes the older ISO of its edition and kernel with its manifest.

Compare a manifest with the one of an earlier build to see what changed between them. The continuous integration writes this list for every build as the `.manifest.changes` artifact, see [Continuous integration#Jobs](ci.md#jobs).

## Reproducibility

`repro-check` builds the ISO of an edition, the generic UKIs and the distrobox image twice, each with `--fresh`, and compares the results. Without an argument, it builds `EDITION`:

```console
$ repro-check dr460nized
```

Both runs use the same `VERSION` and `SOURCE_DATE_EPOCH`, see [Building#Reproducible builds](building.md#reproducible-builds). The second run passes `--cache-only=metadata` to mkosi, so it installs from the repository metadata of the first run, and a package update in between does not show up as a difference. The script compares by sha256:

- the erofs images, verity hash trees and root hashes of the `root`, `desktop`, `drivers` and `live` layers
- the ISO
- the rescue and Easy Anti-Cheat UKIs
- every file of the distrobox OCI layout

The copies of both runs stay in `mkosi.cache/repro/a/` and `mkosi.cache/repro/b/`. For each file that differs, `repro-check` writes a [diffoscope](https://diffoscope.org/) report to `mkosi.cache/repro/diffoscope/` when _diffoscope_ is installed. The development shell does not include it, because of its size. To compare one file by hand:

```console
$ nix run nixpkgs#diffoscope -- mkosi.cache/repro/a/<file> mkosi.cache/repro/b/<file>
```

where `<file>` is a path from the list of differing files.

> [!NOTE]
> Six fresh builds take several hours. With `ISO_COMPRESSION=max`, the two ISO builds take longer still.

## See also

- [Building](building.md)
- [Troubleshooting](troubleshooting.md)
- `systemd-nspawn(1)`: [systemd-nspawn manual](https://www.freedesktop.org/software/systemd/man/latest/systemd-nspawn.html)
