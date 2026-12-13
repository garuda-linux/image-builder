# Editions

An edition is an mkosi profile named after it, spread over the layers, see [Architecture#Layers](architecture.md#layers). Editions: _mokka_, _dr460nized_, _dr460nized-gaming_, _kde-lite_, _gnome_, _cinnamon_, _xfce_, _i3_, _sway_, _hyprland_ and the community edition _cosmic_.

## Configuration

| File                                                                       | Content                                                                                         | iso-profiles source                  |
| -------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- | ------------------------------------ |
| `mkosi.images/desktop/mkosi.profiles/<edition>/mkosi.conf`                 | packages, `Environment=EDITION=<edition>`                                                       | `Packages-Desktop`                   |
| `mkosi.images/desktop/mkosi.profiles/<edition>/mkosi.extra/`               | files of the installed desktop                                                                  | `desktop-overlay`                    |
| `.../desktop/.../usr/lib/systemd/system-preset/70-garuda-<edition>.preset` | services and display manager                                                                    | `enable_systemd`, `displaymanager`   |
| `mkosi.images/live/mkosi.profiles/<edition>/mkosi.conf`                    | hostname, live user settings that differ from the shared ones in `mkosi.images/live/mkosi.conf` | `hostname`, `autologin`, `addgroups` |
| `mkosi.images/live/mkosi.profiles/<edition>/mkosi.extra/`                  | files of the live session only, Calamares overrides                                             | `live-overlay`                       |
| `mkosi.images/live/mkosi.extra/.../50-garuda-live.preset`                  | services disabled in every live session                                                         | `disable_systemd_live`               |

Shared trees for several editions, enabled by a drop-in with one `Profiles=|<edition>` line per edition:

| Tree                                          | Drop-in                                                            | Editions                                                              |
| --------------------------------------------- | ------------------------------------------------------------------ | --------------------------------------------------------------------- |
| `mkosi.images/desktop/mkosi.extra.lightdm`    | `mkosi.images/desktop/mkosi.conf.d/50-lightdm.conf`                | cinnamon, i3, xfce: LightDM settings in `lightdm.conf.d`              |
| `mkosi.images/desktop/mkosi.extra.dr460nized` | `mkosi.images/desktop/mkosi.conf.d/50-dr460nized-plasmalogin.conf` | dr460nized, dr460nized-gaming: plasmalogin theme                      |
| `mkosi.images/live/mkosi.extra.plasma`        | `mkosi.images/live/mkosi.conf.d/50-plasma-live.conf`               | dr460nized, dr460nized-gaming, kde-lite, mokka: live session settings |

- The edition's own `mkosi.extra/` overrides the shared tree.
- Desktop files end up on the installed system. Live files do not.

## Change an edition

| Change           | Where                                                                                            |
| ---------------- | ------------------------------------------------------------------------------------------------ |
| packages         | `Packages=` in the desktop `mkosi.conf`                                                          |
| services         | the preset files, one `enable <unit>` or `disable <unit>` line per unit                          |
| files            | the `mkosi.extra/` directory of the desktop or live part, at their path                          |
| live user groups | `LIVE_GROUPS` in the live `mkosi.conf` of the edition, default in `mkosi.images/live/mkosi.conf` |
| installer        | see [Installer](installer.md)                                                                    |

Details in [Common tasks](common-tasks.md). Rebuild and test:

```console
$ build iso <edition>
$ iso-test <edition>
```

## Add an edition

1. Copy an edition with the same desktop:

   ```console
   $ cp --recursive mkosi.images/desktop/mkosi.profiles/mokka \
       mkosi.images/desktop/mkosi.profiles/<edition>
   $ cp --recursive mkosi.images/live/mkosi.profiles/mokka \
       mkosi.images/live/mkosi.profiles/<edition>
   ```

2. Rename the desktop preset file after the edition and adjust its services. Enable the display manager unit there, or there is no login screen.
3. Set `EDITION=` and the packages in the desktop `mkosi.conf`, and `Hostname=` in the live `mkosi.conf`. Set `LIVE_*` only where it differs from the shared values. For a shared tree, add `Profiles=|<edition>` to its drop-in.
4. For other user groups than the shared `users.conf`, add `mkosi.extra/etc/calamares/modules/users.conf` to the live part.
5. For another kernel, add it to `EDITION_KERNEL` in `lib/iso.sh`.
6. Lint, build and test:

   ```console
   $ lint
   $ build iso <edition>
   $ iso-test <edition>
   ```

`scripts/editions.sh` reads the editions from `mkosi.images/desktop/mkosi.profiles/`. `lint` and CI use it, see [Continuous integration#Jobs](ci.md#jobs).

## Variants

### Without the extra packages

`>extra` packages are in `50-extra.conf` of the `base`, `root`, `desktop` and `drivers` layers, matching `Profiles=!kde-lite`. Add an edition to these matches to leave them out.

### Another kernel

`build.sh` passes `-E KERNEL=<kernel>` for editions in `EDITION_KERNEL` (for example `linux-lts` for _xfce_), unless the command sets `-E KERNEL=` itself.

## See also

- [Architecture](architecture.md)
- [Common tasks](common-tasks.md)
- [Installer](installer.md)
- `systemd.preset(5)`: [preset files](https://www.freedesktop.org/software/systemd/man/latest/systemd.preset.html)
