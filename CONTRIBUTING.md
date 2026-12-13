# Contributing

Open merge requests against the default branch of [image-builder](https://gitlab.com/garuda-linux/tools/image-builder). Security issues: see [SECURITY.md](SECURITY.md).

## Development shell

Enter it with `nix develop`, or allow `.envrc` with [direnv](https://direnv.net/). It installs the pre-commit hooks of `flake.nix`. See [Building#Installation](docs/building.md#installation).

## Checks

```console
$ lint
```

- Runs the pre-commit hooks, _shellcheck_, _shfmt_, _ruff_, _yamllint_, _hadolint_ and a mkosi check of every output and edition.
- CI runs the same in the `lint` and `flake-check` jobs, see [CI](docs/ci.md).
- Merge request pipelines lint only and build no images. Test image changes locally, see [Testing](docs/testing.md).

## Commit messages

[Conventional Commits](https://www.conventionalcommits.org/), checked by _commitizen_ (`.cz.yaml`):

```
<type>(<scope>): <summary>
```

- `<type>`: for example `feat`, `fix`, `docs`, `ci`, `style`.
- Body: one line or none.
- Scope is required. Separate several with commas: `fix(iso,lima): ...`.

| Kind    | Scopes                                                                                      |
| ------- | ------------------------------------------------------------------------------------------- |
| output  | `distrobox`, `lima`, `vm`, `uki`, `iso`                                                     |
| edition | each edition of `scripts/editions.sh`, for example `mokka` or `gnome`                       |
| layer   | `layers` for several layers, or `base`, `root`, `desktop`, `live`, `drivers`, `live-initrd` |
| area    | `build`, `secureboot`, `container`, `installer`, `openqa`, `scripts`, `ci`, `docs`, `deps`  |

`scripts/commit-scope.sh` checks the scope as a commit-msg hook and in the `lint` job. Exempt: `ci: ...` (whole pipeline), `bump: ...` (`cz bump`), `Merge ...`, `Revert "..."`.
