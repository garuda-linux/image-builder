# Installer

The live ISO installs Garuda with [Calamares](https://calamares.io/), from the _calamares-garuda_ package. garuda-tools generated its configuration at build time. image-builder ships it as static files in the live layer instead.

## Configuration

The configuration files, relative to `mkosi.images/live/mkosi.extra/`:

| Path                                                | Content                                            |
| --------------------------------------------------- | -------------------------------------------------- |
| `etc/calamares/settings.conf`                       | the module sequence, branding and general switches |
| `etc/calamares/modules/<module>.conf`               | one file per configured module                     |
| `usr/share/calamares/branding/garuda/branding.desc` | product names, window size, sidebar colours        |

`<module>` is the Calamares module name, for example `users`.

### Change a setting for all editions

Edit the file in `mkosi.images/live/mkosi.extra/etc/calamares/`.

### Change a setting for one edition

Copy the file to the same path under `mkosi.images/live/mkosi.profiles/<edition>/mkosi.extra/` and edit the copy. The copy replaces the shared file in that edition, see [Common tasks#Override a shared file in one edition](common-tasks.md#override-a-shared-file-in-one-edition). As of November 2026, only _dr460nized-gaming_ does this, with `modules/users.conf` for its extra groups.

### Change the module sequence

Edit `settings.conf`. Each module in the `exec` part that needs settings has a file in `modules/`.

### Validate a changed file

Check that a changed file is valid YAML before building, for example with _yq_:

```console
$ yq eval . mkosi.images/live/mkosi.extra/etc/calamares/modules/users.conf >/dev/null
```

Then rebuild and test an installation, see [Testing#Live ISO](testing.md#live-iso).

The codename in `branding.desc` is the placeholder `@CODENAME@`. `mkosi.postinst.chroot` of the live layer replaces it with `DISTRIB_CODENAME` from `/etc/lsb-release` of the _garuda-lsb_ package.

## Installation process

The installer works offline:

1. The _partition_ and _mount_ modules create the Garuda btrfs subvolumes `@`, `@home`, `@root`, `@srv`, `@cache`, `@log` and `@tmp`. With _Erase disk_, the root partition gets the x86-64 root type of the Discoverable Partitions Specification and the label `garuda` (`partitionLayout` in `partition.conf`), so that the signed [generic UKIs](building.md#generic-uki) find it without `root=`. In manual partitioning, the type is up to the user.
2. _unpackfs_ copies `/run/garuda/install`, the `root` and `desktop` layers of the ISO, with _rsync_ (`sourcefs: "file"`).
3. _ghtcfg_ installs the drivers from the offline repository `/opt/ght/pkg` of the `drivers` layer.
4. _services-systemd_ only sets the graphical target. All other services come from the preset files, which were already applied in the copied layers.
5. _postcfg_ creates the pacman keyring of the new system and rebuilds the initramfs: it removes the microcode package of the other CPU vendor, which triggers the dracut pacman hook, or runs `dracut-rebuild` itself when the vendor is unknown.
6. _bootloader_ installs _systemd-boot_ on the ESP at `/efi` (2 GiB in automatic partitioning, at least 1 GiB when an existing ESP is picked), writes `/etc/kernel/cmdline` and runs `kernel-install add` for every kernel, which builds the UKIs with the configuration in `/etc/kernel/`, see [Architecture#systemd-boot](architecture.md#systemd-boot). The new system carries no GRUB.
7. _shellprocess@snapshot_ creates the `/.snapshots` subvolume and a permanent snapper snapshot "Fresh install", pinned with the userdata `sdboot=pin`, then runs `snapper-sdboot sync` to add its boot entry. Failures do not stop the installation.
8. _preservefiles_ copies the installer log to `/var/log/Calamares-install.log` of the new system.

The initramfs images in `/boot` are built in the `root` layer and rebuilt by _postcfg_ for the installed system. No separate _dracut_ module runs.

### Keyboard layout

The keyboard page also sets the layout of the running live session, so that the user types the LUKS passphrase with the layout that later unlocks the disk. On X11, Calamares calls _setxkbmap_. On Wayland it sets the layout through _systemd-localed_, which running compositors ignore, so `keyboard.conf` turns on a writer for each desktop:

| Key        | Desktop    | How                                                     |
| ---------- | ---------- | ------------------------------------------------------- |
| `kwin`     | KDE Plasma | `kwriteconfig6 --notify` on `kxkbrc` in the live home   |
| `gnome`    | GNOME      | `gsettings set org.gnome.desktop.input-sources sources` |
| `hyprland` | Hyprland   | `hyprctl eval` with `hl.config`                         |
| `sway`     | Sway       | `swaymsg input type:keyboard xkb_layout`                |
| `cosmic`   | COSMIC     | `xkb_config` of `com.system76.CosmicComp`               |

Calamares runs as root, which cannot connect to the session bus of the live user, so the writers run as UID 1000 through _sudo_. `hyprland`, `sway` and `cosmic`, and the KWin writer with `--notify`, come from a patch of _calamares-garuda_.

### Encryption

The UKIs sit on the ESP, which is not encrypted, and contain the initramfs. The _luksbootkeyfile_ and _dracutlukscfg_ modules are therefore not in the sequence: they create `/crypto_keyfile.bin` and put it into the initramfs, so anyone with the disk could read it from the ESP and unlock the root partition. GRUB needed the keyfile to avoid a second passphrase prompt after it had unlocked the encrypted `/boot`. With _systemd-boot_, the initramfs asks for the passphrase, from `rd.luks.uuid=` on the kernel command line, and _fstab_ writes `none` as the key of `/etc/crypttab`.

The patched _bootloader_ module writes `root=UUID=` with the UUID of the file system in the container, not `root=/dev/mapper/luks-…`. _snapper-tools_ recognizes a snapshot boot only by `root=UUID=` and otherwise does not offer to restore the booted snapshot.

The patched _fstab_ module names the encrypted file systems in `/etc/fstab` by their `UUID=` as well. `fstab.conf` adds `nofail` to `/etc/crypttab`, and `mount.conf` adds `nofail` to `/efi`. With the mapper path in `/etc/fstab`, the [generic UKIs](building.md#generic-uki) ended in emergency mode: they open the container as `/dev/mapper/root` and may lack the module for `/efi`.

The installed `loader.conf` has `default @saved`, set with `loaderDefault` of the patched _bootloader_ module. _systemd-boot_ starts the entry that booted last again, for example Windows. A snapshot picked at the boot menu would stay the default as well, so `snapper-sdboot-reset-saved.service` removes the saved entry when it names a snapshot. The next boot then starts the first entry, the newest kernel. One-shot boots with `snapper-sdboot boot-once` are never saved, see [Architecture#Snapshot entries](architecture.md#snapshot-entries).

A failed boot ends in emergency mode. `garuda-boot-failure.service` of _garuda-dracut-support_ then logs the failed units with priority `emerg`, which _systemd-bsod_ shows full screen with a QR code of the message, in the initramfs and in the installed system. _systemd-bsod_ does not run in virtual machines (`ConditionVirtualization=no`).

The installed `loader.conf` has `editor no`, so the kernel command line cannot be changed at the boot menu, for example to `init=/bin/bash`. Without Secure Boot this does not stop someone who can write to the ESP. To change the options, edit `/etc/kernel/cmdline` and rebuild the UKIs with `kernel-install add` for each kernel, or boot the live ISO when the system does not start.

## Known issues

The installer supports offline installation only. The garuda-tools options for _netinstall_, OEM mode and ZFS are not ported.

## See also

- [Calamares module documentation](https://github.com/calamares/calamares/tree/calamares/src/modules)
- [Editions](editions.md)
- [Testing](testing.md)
