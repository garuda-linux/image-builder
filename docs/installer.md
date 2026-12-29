# Installer

The live ISO installs Garuda with [Calamares](https://calamares.io/) from _calamares-garuda_. Its configuration is static files in the live layer.

## Configuration

Paths relative to `mkosi.images/live/mkosi.extra/`:

| Path                                                | Content                                            |
| --------------------------------------------------- | -------------------------------------------------- |
| `etc/calamares/settings.conf`                       | the module sequence, branding and general switches |
| `etc/calamares/modules/<module>.conf`               | one file per configured module                     |
| `usr/share/calamares/branding/garuda/branding.desc` | product names, window size, sidebar colours        |

### Change a setting for all editions

Edit the file in `mkosi.images/live/mkosi.extra/etc/calamares/`.

### Change a setting for one edition

Copy the file to the same path under `mkosi.images/live/mkosi.profiles/<edition>/mkosi.extra/` and edit the copy, see [Common tasks#Override a shared file in one edition](common-tasks.md#override-a-shared-file-in-one-edition). Only _dr460nized-gaming_ does this (`modules/users.conf`), as of November 2026.

### Change the module sequence

Edit `settings.conf`. Each `exec` module with settings has a file in `modules/`.

### Validate a changed file

```console
$ yq eval . mkosi.images/live/mkosi.extra/etc/calamares/modules/users.conf >/dev/null
```

Then rebuild and test an installation, see [Testing#Live ISO](testing.md#live-iso).

`branding.desc` has the codename placeholder `@CODENAME@`. The live `mkosi.postinst.chroot` fills in `DISTRIB_CODENAME` from `/etc/lsb-release` (_garuda-lsb_).

## Installation process

Offline only:

1. _partition_ and _mount_ create the subvolumes `@`, `@home`, `@root`, `@srv`, `@cache`, `@log` and `@tmp`. _Erase disk_ gives the root partition the x86-64 root type of the Discoverable Partitions Specification and the label `garuda` (`partitionLayout` in `partition.conf`). The signed [generic UKIs](building.md#generic-uki) find it without `root=`. Manual partitioning leaves the type to the user.
2. _unpackfs_ copies `/run/garuda/install` (the `root` and `desktop` layers) with _rsync_ (`sourcefs: "file"`).
3. _ghtcfg_ installs drivers from the offline repository `/opt/ght/pkg` of the `drivers` layer.
4. _services-systemd_ only sets the graphical target. Other services come from the presets.
5. _postcfg_ creates the pacman keyring and rebuilds the initramfs. It removes the other vendor's microcode package, or runs `dracut-rebuild` when the vendor is unknown.
6. _bootloader_ installs _systemd-boot_ on the ESP at `/efi` (2 GiB automatic, at least 1 GiB for an existing ESP). It writes `/etc/kernel/cmdline` and runs `kernel-install add` per kernel, see [Architecture#systemd-boot](architecture.md#systemd-boot). No GRUB.
7. _contextualprocess@recovery_ installs the `garuda-recovery` package of the ISO, unless the box on the recovery page was unchecked. Failures do not stop the install. See [Recovery](recovery.md).
8. _shellprocess@snapshot_ creates `/.snapshots` and the permanent snapshot "Fresh install" (userdata `sdboot=pin`), then runs `snapper-sdboot sync`. Failures do not stop the install.
9. _preservefiles_ copies the log to `/var/log/Calamares-install.log`.

No separate _dracut_ module runs.

### Keyboard layout

The keyboard page also sets the live session layout, so the LUKS passphrase is typed with the right layout. X11 uses _setxkbmap_. On Wayland, `keyboard.conf` enables one writer per desktop:

| Key        | Desktop    | How                                                     |
| ---------- | ---------- | ------------------------------------------------------- |
| `kwin`     | KDE Plasma | `kwriteconfig6 --notify` on `kxkbrc` in the live home   |
| `gnome`    | GNOME      | `gsettings set org.gnome.desktop.input-sources sources` |
| `hyprland` | Hyprland   | `hyprctl eval` with `hl.config`                         |
| `sway`     | Sway       | `swaymsg input type:keyboard xkb_layout`                |
| `cosmic`   | COSMIC     | `xkb_config` of `com.system76.CosmicComp`               |

- The writers run as UID 1000 through _sudo_, since root cannot reach the live user's session bus.
- `hyprland`, `sway`, `cosmic` and `--notify` for KWin come from a _calamares-garuda_ patch.

### Encryption

- _luksbootkeyfile_ and _dracutlukscfg_ are not in the sequence. The keyfile would sit readable in the UKI on the unencrypted ESP.
- The initramfs asks for the passphrase from `rd.luks.uuid=`. _fstab_ writes `none` as the key in `/etc/crypttab`.
- The patched _bootloader_ writes `root=UUID=` of the file system in the container, not `root=/dev/mapper/luks-…`. _snapper-tools_ needs it to offer restoring a booted snapshot.
- The patched _fstab_ uses `UUID=` for encrypted file systems in `/etc/fstab`. A mapper path breaks the [generic UKIs](building.md#generic-uki), which open the container as `/dev/mapper/root`.
- `fstab.conf` adds `nofail` to `/etc/crypttab`. `mount.conf` adds `nofail` to `/efi`.
- `loader.conf` has `default @saved` (`loaderDefault`). `snapper-sdboot-reset-saved.service` clears the saved entry when it names a snapshot. `snapper-sdboot boot-once` is never saved, see [Architecture#Snapshot entries](architecture.md#snapshot-entries).
- On a failed boot, `garuda-boot-failure.service` (_garuda-dracut-support_) logs failed units at `emerg`. _systemd-bsod_ shows them full screen with a QR code. It does not run in VMs (`ConditionVirtualization=no`).
- `loader.conf` has `editor no`. Without Secure Boot, anyone with write access to the ESP can still change it.
- To change kernel options, edit `/etc/kernel/cmdline` and run `kernel-install add` per kernel, or use the live ISO when the system does not boot.

## Known issues

Offline install only. _netinstall_, OEM mode and ZFS are not ported.

## See also

- [Calamares module documentation](https://github.com/calamares/calamares/tree/calamares/src/modules)
- [Editions](editions.md)
- [Testing](testing.md)
