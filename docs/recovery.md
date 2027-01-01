# Recovery

The recovery is a small system for repairing an install that does not boot. It is a single signed UKI of about 100 MB on the ESP, which runs entirely from its initrd. The installer adds it by default. The design follows [cachyos-recovery](https://github.com/CachyOS/cachyos-recovery). The menu is [garuda-recovery-tui](https://gitlab.com/garuda-linux/applications/garuda-recovery-tui).

## What it covers

| Failure                               | Snapshot entries | Generic UKI | Live USB | Recovery |
| ------------------------------------- | ---------------- | ----------- | -------- | -------- |
| Broken update or configuration in `@` | yes              | no          | yes      | yes      |
| Broken kernel or initramfs            | partly           | yes         | yes      | yes      |
| Snapshot entry missing on the ESP     | no               | no          | yes      | yes      |
| systemd-boot broken                   | no               | no          | yes      | yes      |
| ESP or btrfs damaged                  | no               | no          | yes      | no       |

If _systemd-boot_ does not start, select "Garuda Linux recovery" in the boot menu of the firmware. The recovery has no network, so it can only use what is on the disk. If the ESP or the btrfs file system is damaged, use a live USB instead.

## Image

The `recovery` layer (`mkosi.images/recovery/`) does not build on another layer. `MakeInitrd=yes` makes the tree an initrd:

- _linux-lts_ has only the modules for disks, keyboards and the file systems of an install (`KernelModules=`). There is no firmware.
- The main packages are _systemd_, _btrfs-progs_, _cryptsetup_, _kexec-tools_, _garuda-recovery-tui_ and _kmscon_. _tpm2-tss_ and _libfido2_ are for the tokens of LUKS2. _ttf-dejavu_ is the font of _kmscon_.
- `/etc/kmscon/kmscon.toml` sets the font size and the colors. Every edition has the colors of Garuda Mokka.
- `initrd.target` links to `garuda-recovery.target`, so systemd starts `garuda-recovery.service` instead of mounting a root file system. The service runs `/usr/lib/garuda-recovery/bootstrap` on tty1, which starts _kmscon_ with `garuda-recovery-tui start`. If the service fails, `emergency.target` opens a root shell.
- `RemoveFiles=` removes what the initrd does not need, such as locales, time zones, the hwdb and Python. The list comes from cachyos-recovery.

_garuda-recovery-tui_ comes from the _garuda_ repository. To build the recovery with an unreleased version, put the package into `mkosi.packages/`. See [Building#Local packages](building.md#local-packages).

`lib/recovery.sh` packs the tree into the UKI. See [Building#Recovery](building.md#recovery) for the steps. The kernel command line is `quiet rd.systemd.gpt_auto=0 SYSTEMD_SULOGIN_FORCE=1` plus `vt.default_red=`, `vt.default_grn=` and `vt.default_blu=`:

- `rd.systemd.gpt_auto=0` keeps _systemd-gpt-auto-generator_ from asking for the passphrase of the root partition first.
- `SYSTEMD_SULOGIN_FORCE=1` allows the root shell of `emergency.target` without a root password.
- `vt.default_*` sets the colors of the passphrase prompt, which appears before _kmscon_ starts, to those of the menu.
- There is no `root=`, since the command line is signed with the UKI and has to fit every install. The menu searches for the installed system instead.

## Menu

Before the menu starts, `garuda-recovery-unlock.service` runs `/usr/lib/garuda-recovery/unlock`, which opens every LUKS partition with `systemd-cryptsetup attach`. The mappings are named `luks-<UUID>`, as Calamares names them. The TPM2 and FIDO2 tokens in the LUKS header are tried first. If no token works, the console password agent asks for the passphrase on tty1.

After three wrong or empty passphrases, the partition stays locked and the menu starts without it. To try again, select _Unlock disks_. In this case `unlock` also starts `systemd-tty-ask-password-agent`, because `systemd-cryptsetup attach` does not ask on the terminal itself.

The menu searches for btrfs file systems with a subvolume `@` that contains `usr/lib/os-release`. Partitions with the x86-64 root partition type, which Calamares sets, are listed first. If there is more than one system, the menu asks which one to use. The top level of the file system is mounted read-only at `/run/garuda-recovery/top`, and `@` at `/sysroot`.

| Action                           | What it does                                                                                              |
| -------------------------------- | --------------------------------------------------------------------------------------------------------- |
| Boot a btrfs snapshot            | loads the kernel and initramfs in the `/boot` of the snapshot with _kexec_ and starts them                |
| Roll back to a btrfs snapshot    | makes the snapshot the installed system, see [Rollback](#rollback)                                        |
| Repair the boot loader           | `bootctl install --variables=yes`, rebuilds the UKIs and a missing `loader.conf` in a chroot of `@`       |
| Show the journal                 | the messages of a past boot, all or the errors only, from `@log` or the `/var/log/journal` of `@`         |
| Scrub the file system            | `btrfs scrub start -B`, with the top level writable meanwhile so bad blocks are repaired from a good copy |
| Check the file system            | `btrfs check --readonly` with the file system unmounted                                                   |
| Chroot into the installed system | a root shell in `@`, writable, with the ESP and the API file systems mounted                              |
| Unlock disks                     | runs `unlock` again on the terminal, shown while a LUKS partition is locked                               |
| Shell                            | a root shell of the recovery                                                                              |
| Reboot, Power off                |                                                                                                           |

The snapshot list shows the read-only snapshots below `@/.snapshots`, newest first, with the description and type from the _snapper_ `info.xml`.

### Snapshot boot

- `/boot` is in `@`, so every snapshot has the kernel and the initramfs that match its modules.
- The command line is the `/etc/kernel/cmdline` of the snapshot plus `rootflags=subvol=<path>`. btrfs mounts the last `subvol=`, as with the [snapshot entries](architecture.md#snapshot-entries).
- The `50btrfs-snapshot-overlay` module of _garuda-dracut-support_ in the initramfs puts a RAM layer over the read-only snapshot.
- The kernel is loaded with `kexec_file_load`. If that fails, `kexec_load` is used.

### Rollback

`garuda-recovery-tui rollback [--keep-old-root] <path>` does the same from a shell. The rollback has four steps:

1. `/usr/lib/garuda/kernel-install-uki add` adds the UKIs of the snapshot's kernels to the ESP, in a chroot of the snapshot with a RAM layer on top. Snapshots without _garuda-systemd-boot_ use `kernel-install add-all`. The UKIs of the current system stay. If a kernel of the snapshot has no initramfs in `/boot`, this step fails and the installed system stays as it is.
2. A writable copy of the snapshot replaces `@`. The nested subvolumes of the old root, such as `/.snapshots`, move into the new one. `@home` and the other top-level subvolumes are not touched. If this step fails, the old root is renamed back to `@`.
3. _kernel-install_ removes the UKIs of kernels that only the old root had, so the boot menu does not start a kernel whose modules are gone.
4. The old root is deleted, or kept as `@oldroot.<date>` if you chose that. A kept old root has no nested subvolumes and no boot entries of its own kernels.

Errors in the last two steps are shown, but the rollback is complete at that point. If the rollback was interrupted halfway, for example by a power loss, there may be an `@oldroot.<date>` but no `@`. The menu then offers to rename the old root back to `@`.

The snapshot entries of _snapper-sdboot_ stay valid, since `/.snapshots` keeps its path. They are rebuilt with the next snapshot.

## Package

The `garuda-recovery` package installs the UKI to `/usr/lib/garuda-recovery/`, with _shim_, _MokManager_ and the enrollment certificate in a signed build. Its pacman hooks run `garuda-recovery-link`:

- It adds the boot menu entry with `bootctl link`. The entry token `garuda-recovery` keeps it apart from the entries of the system's own UKIs.
- It adds the firmware entry "Garuda Linux recovery" with `efibootmgr --create-only`, outside `BootOrder`. In a signed build this entry starts `garuda-recovery/shimx64.efi` next to the linked UKI, with the UKI as the second stage, so it boots with Secure Boot on once the Garuda CA is in the MOK list. An unsigned build starts the UKI itself. If the firmware entry cannot be added, the boot menu entry still works.
- Removing the package removes both entries and the `garuda-recovery` directory on the ESP. Systems without _systemd-boot_ are left alone.

| Package                          | Source of the UKI                          | Used by                      |
| -------------------------------- | ------------------------------------------ | ---------------------------- |
| `mkosi.images/recovery/package/` | the ISO build, `lib/recovery.sh`           | the installer, offline       |
| `garuda-recovery` of pkgbuilds   | the `garuda-recovery` package registry, CI | updates of installed systems |

Both use the build date as `pkgver`, so the next version in the repository replaces the package of the ISO.

## Installation

1. The recovery page (`notesqml@recovery`, `/etc/calamares/qml/recovery.qml`) comes after the partition page, with the box checked. It writes `garudaRecovery` (`install` or `none`) to the global storage.
2. _contextualprocess@recovery_ copies `/usr/share/garuda/recovery/garuda-recovery-*.pkg.tar.zst` of the live system into the target and installs it with `pacman -U`. `SNAP_PAC_SKIP=y` prevents snapshots around it. This runs after _bootloader_ and before the "Fresh install" snapshot, so the snapshot contains the package. If this fails, the installation continues without the recovery.
