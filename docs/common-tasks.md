# Common tasks

After each change, see [Build and test a change](#build-and-test-a-change).

## Packages

`Packages=` in an `mkosi.conf`, one per indented line. `#` starts a comment.

### Where a package belongs

| The package is needed                                 | File                                                       |
| ----------------------------------------------------- | ---------------------------------------------------------- |
| everywhere, also in the distrobox container           | `mkosi.images/base/mkosi.conf`                             |
| on every booted system (kernel, firmware, disk tools) | `mkosi.images/root/mkosi.conf`                             |
| on every desktop edition                              | `mkosi.images/desktop/mkosi.conf`                          |
| on one edition                                        | `mkosi.images/desktop/mkosi.profiles/<edition>/mkosi.conf` |
| only in the live session (installer, rescue tools)    | `mkosi.images/live/mkosi.conf`                             |
| only in the live session of one edition               | `mkosi.images/live/mkosi.profiles/<edition>/mkosi.conf`    |
| only in the distrobox container                       | `mkosi.profiles/distrobox/mkosi.conf`                      |
| only on the Lima image                                | `mkosi.profiles/lima/mkosi.conf`                           |
| as an offline driver for the installer                | `DRIVER_PACKAGES` in `mkosi.images/drivers/mkosi.conf`     |

- `>extra` packages of garuda-tools go to the layer's `mkosi.conf.d/50-extra.conf`. _kde-lite_ leaves them out.
- `desktop` and lower layers end up on the installed system. `live` does not.

### Add a package for all editions

Add it to `mkosi.images/desktop/mkosi.conf` under the matching comment:

```ini
Packages=
        ...
        # Garuda specific
        garuda-toolbox-git
        garuda-new-tool
```

Build one edition locally. CI builds the rest.

### Add a package to one edition

Add it to `mkosi.images/desktop/mkosi.profiles/<edition>/mkosi.conf`:

```ini
[Content]
Packages=
        ...
        # Other apps
        mpv
        new-app
```

### Remove a package

Delete its line. Dependencies of other packages stay installed. Check the manifest:

```console
$ grep --only-matching '"name": "<package>"' mkosi.output/garuda-<edition>-*.iso.manifest
```

### Change the kernel

- Default: `Environment=KERNEL=` in `mkosi.conf`.
- Per edition: `EDITION_KERNEL` in `lib/iso.sh`.
- One build only:

```console
# ./build.sh iso mokka -E KERNEL=linux-lts
```

## Services

Preset files in `usr/lib/systemd/system-preset/` of a layer's `mkosi.extra/`:

| Scope                                    | File                                                                                                                |
| ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------- |
| every desktop edition                    | `mkosi.images/desktop/mkosi.extra/usr/lib/systemd/system-preset/80-garuda-desktop.preset`                           |
| one edition, also after the installation | `mkosi.images/desktop/mkosi.profiles/<edition>/mkosi.extra/.../70-garuda-<edition>.preset`                          |
| the live session of every edition        | `mkosi.images/live/mkosi.extra/.../60-garuda-live.preset` (enable), `50-garuda-live.preset` (disable)               |
| the live session of one edition          | `mkosi.images/live/mkosi.profiles/<edition>/mkosi.extra/.../50-garuda-<edition>-live.preset`, create it when needed |

- Add `enable sshd.service` or `disable preload.service`. Format: `systemd.preset(5)`.
- The lower file number wins.
- The build fails when an enabled unit does not exist.
- The build fails when a higher-numbered file disables a unit a lower one enables.
- A unit a package enables in `post_install` also needs a preset line. Arch's `99-default.preset` disables everything else.
- `80-garuda-base.preset` and `80-garuda-desktop.preset` name the package of each unit.
- User units go to `usr/lib/systemd/user-preset/`. Every user unit with `[Install]` is enabled unless disabled there. `80-garuda-desktop.preset` disables `waybar.service`.
- The build checks only system presets.

## Files

Files under `mkosi.extra/` land at the same path. `mkosi.images/desktop/mkosi.extra/etc/vconsole.conf` becomes `/etc/vconsole.conf`.

| Scope                                    | Directory                                                    |
| ---------------------------------------- | ------------------------------------------------------------ |
| every system, also the container         | `mkosi.images/base/mkosi.extra/`                             |
| every desktop edition                    | `mkosi.images/desktop/mkosi.extra/`                          |
| one edition, also after the installation | `mkosi.images/desktop/mkosi.profiles/<edition>/mkosi.extra/` |
| the live session of every edition        | `mkosi.images/live/mkosi.extra/`                             |
| the live session of one edition          | `mkosi.images/live/mkosi.profiles/<edition>/mkosi.extra/`    |

Files for new users go to `etc/skel/`.

### Override a shared file in one edition

Put the edition's version at the same path in its `mkosi.extra/`. It replaces the whole shared file, so copy the shared one first. Example from _dr460nized-gaming_:

```text
mkosi.images/live/mkosi.profiles/dr460nized-gaming/mkosi.extra/etc/calamares/modules/users.conf
```

### File owner and mode

Files are owned by root with the Git mode (`0644` or `0755`). For other owners or modes, add `chown` or `chmod` to the layer's `mkosi.postinst.chroot`, like `/var/lib/plasmalogin/.config` in `desktop`.

## Local settings

Copy `mkosi.local.conf.example` to `mkosi.local.conf` and uncomment what you need:

```ini
[Build]
Environment=KERNEL=linux-lts
Incremental=no
```

Git ignores `mkosi.local.conf`. `build.sh` options override it.

## Build and test a change

1. Lint:

   ```console
   $ lint
   ```

2. Build the affected output. One edition is enough for a shared change:

   ```console
   $ build iso mokka
   ```

   Only changed layers are rebuilt, see [Building#Incremental builds](building.md#incremental-builds). `--rebuild-layer <layer>` rebuilds a layer and those above. `--fresh` rebuilds all:

   ```console
   $ build --fresh iso mokka
   ```

3. Test, see [Testing](testing.md):

   ```console
   $ iso-test mokka
   ```

4. Commit. A push to the default branch builds affected outputs, see [Continuous integration#Triggers](ci.md#triggers). Force a build with `[build mokka]` or `[build all]` in the commit message.

## See also

- [Editions](editions.md), to add a new edition
- [Installer](installer.md), to change the Calamares configuration
- [Building](building.md)
- `systemd.preset(5)`: [preset files](https://www.freedesktop.org/software/systemd/man/latest/systemd.preset.html)
