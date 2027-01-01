# Continuous integration

`.gitlab-ci.yml` builds and publishes the images. Build jobs run `build.sh` in the builder image from `ci/Containerfile`.

## Configuration

1. Runners of [infra-nix](https://gitlab.com/garuda-linux/infra-nix):

   | Runner                | Tag              | Jobs                                                          |
   | --------------------- | ---------------- | ------------------------------------------------------------- |
   | `hope-nix-privileged` | `nix-privileged` | build jobs, `builder` and `openqa-image` (with `docker:dind`) |
   | `hope-nix-caching`    | `nix`            | `flake-check`                                                 |
   | any                   | none             | `lint`, `iso:generate`                                        |

   `hope-nix-privileged` is privileged, has `/dev/kvm` and is _Protected_, see [Protected refs](#protected-refs).

2. Enable the container registry and the package registry.
3. Build the builder image: run a web pipeline on the default branch with `only_builder`.
4. Add a weekly pipeline schedule on the default branch under _Build > Pipeline schedules_.
5. With openQA: add a second weekly schedule with the input `only_openqa_image`, see [openQA](#openqa).
6. Add [pkgbuilds](https://gitlab.com/garuda-linux/pkgbuilds) to the job token allowlist. Its update schedule triggers a pipeline with the input `only_uki` when a kernel or systemd version is not in the package registry yet (`ci/uki-outdated.sh`).
7. Under _Settings > CI/CD > Variables_, set _Minimum role to use pipeline variables_ to _No one allowed_. Otherwise a pipeline variable can replace `BUILDER_IMAGE`.
8. Under _Settings > Packages and registries > Container registry > Protected container repositories_, allow only maintainers to push and delete `builder` and `openqa*`.

### Protected refs

Build jobs give root on the build host and run only for protected refs (`CI_COMMIT_REF_PROTECTED`). Only `lint` and `iso:generate` run on every branch.

Protect the default branch under _Settings > Repository > Protected branches_ for maintainers only. Unprotected branches build nothing, also with a `[build ...]` tag.

### Shared paths

Add a new build input to these lists:

- distrobox, Lima, UKI: the `.paths` anchors in `.gitlab-ci.yml` plus each job's `changes:` rule
- recovery: only the `changes:` rule of the job
- ISOs: `STAMP_PATHS` in `ci/iso_pipeline.py`, see [ISO stamps](#iso-stamps)

After a pipeline change that needs a build, use `[build all]`.

## Usage

### Jobs

| Stage   | Job                 | Purpose                                                                                                                     |
| ------- | ------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| builder | `builder`           | builds `builder:latest`                                                                                                     |
| builder | `openqa-image`      | builds `openqa:latest` and `openqa-worker:latest`, see [openQA](#openqa)                                                    |
| builder | `staging-cleanup`   | deletes stale ISO staging directories, see [openQA](#openqa)                                                                |
| lint    | `lint`              | runs `scripts/lint.sh`                                                                                                      |
| lint    | `iso:generate`      | writes the ISO child pipeline                                                                                               |
| lint    | `flake-check`       | runs `nix flake check` (pre-commit hooks of `flake.nix`)                                                                    |
| build   | `distrobox`         | builds and boot-checks the distrobox image                                                                                  |
| build   | `lima`              | builds and boot-checks the Lima image                                                                                       |
| build   | `uki`               | builds the generic and EAC UKIs and systemd-boot, signed with `SB_KEY`, `SB_CERT`, `SB_CA_CERT`                             |
| build   | `recovery`          | builds the recovery UKI, signed with the same variables                                                                     |
| build   | `iso`               | runs the child pipeline: `iso:<edition>`, `openqa:<edition>:<scenario>`, `publish:<edition>`, `cleanup:<edition>`, `notify` |
| publish | `publish:distrobox` | pushes, signs and attests `garuda-distrobox:latest` and `:<version>`                                                        |
| publish | `publish:lima`      | signs and uploads the `garuda-lima` package                                                                                 |
| publish | `publish:uki`       | signs and uploads the `garuda-uki` and `systemd-boot-signed` packages                                                       |
| publish | `publish:recovery`  | signs and uploads the `garuda-recovery` package                                                                             |

```mermaid
flowchart LR
  subgraph s1 [builder]
    builder[builder image]
  end

  subgraph s2 [lint]
    lint[lint]
    flake[flake-check]
    generate[iso:generate]
  end

  subgraph s3 [build, one job at a time on the build host]
    distrobox[distrobox] --> dcheck[boot-check] --> publish[publish:distrobox: push, sign, attest]
    lima[lima] --> lcheck[boot-check] --> upload[publish:lima: package upload]
    uki[uki] --> usign[sign with SB_KEY] --> uupload[publish:uki: package upload]
    recovery[recovery] --> rsign[sign with SB_KEY] --> rupload[publish:recovery: package upload]
    trigger[iso] --> child

    subgraph child [child pipeline]
      edition1[iso:mokka] --> test1[openqa:mokka:scenario ...] --> publish1[publish:mokka] --> cleanup1[cleanup:mokka]
      edition2[iso:edition ...] --> test2[openqa:edition ...:scenario ...] --> publish2[publish:edition ...] --> cleanup2[cleanup:edition ...]
    end
  end

  lint & flake --> distrobox & lima & uki & recovery & trigger
  generate -- iso-pipeline.yml --> trigger
```

- `builder` runs on a default-branch push changing `ci/Containerfile` and with `only_builder`.
- Protected branches other than the default branch stop after the boot check, without publishing.
- `distrobox`, `lima`, `uki` and `recovery` stage their output in `/cache/publish/<output>/<pipeline>/`. `publish:<output>` signs, uploads and removes it.
- All build jobs, ISO jobs included, share the resource group `build-host`.
- Timeouts: 1 hour per build job, 3 hours for an ISO job with `ISO_COMPRESSION=max`.
- ISOs build with `ISO_COMPRESSION=balanced` (see [Building#Compression](building.md#compression)). For a release, set the `iso_compression` input to `max`.
- On the default branch, a new push cancels only `iso:generate` and `iso:<edition>` of the older push pipeline.

Shared state:

- `ci/shared-state.sh` links `mkosi.output/`, `mkosi.cache/` and `mkosi.workspace/` to `/cache/image-builder/`.
- Reuse follows layer stamps and the package check, see [Building#Incremental builds](building.md#incremental-builds).
- The tools tree `/cache/image-builder-tools/` is used while its `key` file matches `mkosi.conf`, `mkosi.conf.d/` and the mkosi version. `ci/shared-state.sh save-tools` replaces it.

`distrobox` and `lima` must pass [boot-check](testing.md#boot-check) to publish.

Every build job keeps its package manifest and a `.manifest.changes` changelog (`ci/package-changes.sh`) for a month.

### Renovate

[Renovate](https://docs.renovatebot.com/) reads `renovate.json` and opens merge requests for:

- `ToolsTreeSnapshot=` in `mkosi.conf` and the Arch base tag in `ci/Containerfile`, in one merge request (commit tagged `[build distrobox]`). The base tag and `ARCH_SNAPSHOT` must match (`scripts/lint.sh`).
- container images of `.gitlab-ci.yml`, `ci/iso_pipeline.py` and `ci/openqa.Containerfile`
- `flake.lock`
- _shim_ (`SHIM_VERSION` in `lib/secureboot.sh`)
- _nix-direnv_ in `.envrc`

Renovate runs `ci/renovate-hashes.sh` for the download hashes and `ARCH_SNAPSHOT`. The runner must allow it in `allowedCommands`. Test a _shim_ bump with a signed ISO build before merging. It fails when `shimx64.efi` has no Microsoft UEFI CA signature (`ci/ms-uefi-2011.pem`, `ci/ms-uefi-2023.pem`).

Nothing is merged automatically.

### ISO child pipeline

`ci/iso_pipeline.py` writes one job per edition of `scripts/editions.sh` that needs a build, or a single `no-iso` job.

### openQA

With `OPENQA_DISTRI_URL` set, each `iso:<edition>` is followed by one `openqa:<edition>:<scenario>` job per scenario: `install`, `encrypted`, `live-modes`, `cdrom` and `secureboot` (see the test repository's `docs/tests.md`). `publish:<edition>` needs all of them. Timeouts: `OPENQA_SCENARIOS` in `ci/iso_pipeline.py`.

Tests run on the build host. Results go to `https://openqa.garudalinux.org` (infra-nix `compose/openqa`). `ci/openqa-gate.sh` runs in `openqa-worker:latest`:

1. Clones the test repository at `OPENQA_DISTRI_REF` and reads the scenario from `scenarios.sh`.
2. Links the ISO to `/var/lib/openqa/share/factory/iso/garuda-<edition>-<pipeline>.iso`. For `GARUDA_ISO_FILE=1` (`encrypted`) it writes `garuda-<edition>-<pipeline>-iso-file.img` with `scripts/iso-file-disk.sh` of the test repository.
3. Joins the Tailnet with `tailscaled` in userspace networking as `openqa-ci-<job ID>`.
4. Starts a worker with class `garuda-ci-<job ID>` and `TERMINATE_AFTER_JOBS_DONE`.
5. Runs `openqa-cli schedule --monitor` for that class. Failed requests are retried for five minutes.

- At most three openQA jobs run at the same time, across all pipelines: one `install`, one `encrypted` and one of the other scenarios (resource groups `openqa-install`, `openqa-encrypted` and `openqa`). Their VMs get at most 24 GB together, the rest is for the other builds of the host.
- Artifacts: `openqa-worker.log` and `tailscaled.log`.
- `encrypted` uses `virtio-vga-gl`, see [GPU for virgl](#gpu-for-virgl).
- CI records no video (`NOVIDEO=1`). The server refuses the upload of a long run with HTTP 413, and openQA then marks the job as incomplete.
- `secureboot` needs a signed ISO (`SB_*` variables of [Publishing](#publishing)). Without `EFI/garuda/garuda-secureboot.cer` in the ESP, the gate exits 77 as an allowed failure.
- Staging: `/publish/iso/<edition>/staging/<pipeline>/`. `cleanup:<edition>` or the next `staging-cleanup` deletes it. Retrying `openqa:<edition>:<scenario>` or `publish:<edition>` after a newer pipeline started finds no ISO.
- `staging-cleanup` needs `READ_PIPELINES` for the job token or `STAGING_API_TOKEN` (`read_api`, masked and protected).
- `CASEDIR` is `OPENQA_DISTRI_URL#OPENQA_DISTRI_REF`.
- `BUILD` is the pipeline ID.
- CI/CD variables:

  | Variable                                 | Content                                                                                                   |
  | ---------------------------------------- | --------------------------------------------------------------------------------------------------------- |
  | `OPENQA_HOST`                            | `https://openqa.garudalinux.org`                                                                          |
  | `OPENQA_API_KEY`, `OPENQA_API_SECRET`    | operator API key from _Manage API keys_, masked and protected                                             |
  | `OPENQA_DISTRI_URL`, `OPENQA_DISTRI_REF` | test repository and tag                                                                                   |
  | `OPENQA_TS_AUTHKEY`                      | reusable, ephemeral, pre-approved Tailscale key with `tag:openqa-ci` (port `20013`), masked and protected |

`openqa-image` builds from `ci/openqa.Containerfile` (OVMF with Microsoft keys: `/usr/share/garuda-openqa/ovmf-ms-*.bin`):

- `openqa:latest`, from `registry.opensuse.org/devel/openqa/containers/isotovideo:qemu-kvm`, for `run-local.sh` of the test repository
- `openqa-worker:latest`, from `registry.opensuse.org/devel/openqa/containers16.1/openqa_worker:latest`, for the gate jobs, with `openqa-cli`

#### GPU for virgl

`QEMU_VIDEO_DEVICE=virtio-vga-gl` renders with `-display egl-headless,gl=on`. The runner needs:

- the `i915` or `xe` driver, so `/dev/dri/card*` and `/dev/dri/renderD128` exist
- `needsGpu = true` in `nixos/hosts/hope.nix` of infra-nix, which passes `/dev/dri` into the nspawn container `gitlab-runner`

Without `/dev/dri/renderD*`, `ci/openqa-gate.sh` drops `QEMU_VIDEO_DEVICE` and the `virgl` module is skipped.

`ci/openqa.Containerfile` with `BASE=openqa-single-instance` builds the local web UI image of the test repository. `openqa-image` needs `OPENQA_DISTRI_URL`. Run it once before the first gate run. See [Testing#openQA](testing.md#openqa).

### Triggers

A build runs on:

- a schedule or web pipeline: every output and edition, or the `editions` input, see [Inputs](#inputs)
- a trigger API pipeline: the `editions` or `only_uki` input only
- a protected tag `YYYYMMDD` (for example `20261201`): every edition ISO, see [ISO artifacts](#iso-artifacts)
- a commit message tag (below): only the tagged outputs
- a default-branch push without a tag: outputs whose files changed. ISOs compare with the published stamp, see [ISO stamps](#iso-stamps).

| Tag                 | Builds                 |
| ------------------- | ---------------------- |
| `[build all]`       | everything             |
| `[build distrobox]` | the distrobox image    |
| `[build lima]`      | the Lima image         |
| `[build uki]`       | the generic UKI        |
| `[build iso]`       | every edition ISO      |
| `[build <edition>]` | the ISO of `<edition>` |

### Inputs

Inputs (`spec:inputs` in `.gitlab-ci.yml`) work in web pipelines, schedules and the trigger API.

| Input               | Values                                          | Effect                                                |
| ------------------- | ----------------------------------------------- | ----------------------------------------------------- |
| `editions`          | `all` or edition names, default empty           | only these ISOs. Empty: the normal build              |
| `iso_compression`   | `balanced` (default), `max`                     | ISO compression                                       |
| `only_builder`      | `false` (default), `true`                       | runs `builder`, `openqa-image` and `staging-cleanup`  |
| `only_openqa_image` | `false` (default), `true`                       | runs `openqa-image` only                              |
| `only_uki`          | `false` (default), `true`                       | runs `uki` and `publish:uki` if a version is missing  |
| `mirror_kind`       | `release` (default), `latest`                   | source of `mirror:<edition>`, see [Mirrors](#mirrors) |
| `mirror_root`       | `image-builder` (default), `image-builder-test` | target of `mirror:<edition>`                          |
| `mirror_dry_run`    | `false` (default), `true`                       | list only                                             |

Add new editions to `editions` and `scripts/editions.sh`.

Trigger with a token from _Settings > CI/CD > Pipeline trigger tokens_:

```console
$ curl --request POST --form token=<token> --form ref=main \
    --form 'inputs[editions]=["mokka","gnome"]' \
    https://gitlab.com/api/v4/projects/garuda-linux%2Ftools%2Fimage-builder/trigger/pipeline
```

### ISO stamps

The stamp hashes the edition name and `git ls-files --stage` of `STAMP_PATHS` in `ci/iso_pipeline.py`.

- `iso:generate` builds an edition when `https://image-builder.garudalinux.org/<edition>/latest/garuda-<edition>.stamp` differs or is missing.
- `ci/iso_pipeline.py --stamp <edition>` prints the stamp of the checkout.

## Publishing

`publish:lima` uploads to the generic package `garuda-lima` as `<version>/garuda-lima-<version>.qcow2` and `latest/garuda-lima.qcow2`:

```text
https://gitlab.com/api/v4/projects/garuda-linux%2Ftools%2Fimage-builder/packages/generic/garuda-lima/latest/garuda-lima.qcow2
```

`publish:uki` uploads to the generic package `garuda-uki`:

- `<version>/`: `garuda-linux-garuda-<version>.efi`, `garuda-linux-garuda-eac-<version>.efi` and their `.sha256` files
- `latest/`: `garuda-linux-garuda.efi` and `garuda-linux-garuda-eac.efi`
- signed builds, under the kernel version: for example `7.3.9-1/garuda-linux-garuda.efi`, `7.3.9-1/garuda-linux-garuda-eac.efi` and `7.3.9-1/garuda-secureboot.crt`

Signed builds also go to the generic package `systemd-boot-signed`, under the systemd version of the root: `systemd-bootx64.efi.signed` and `garuda-secureboot.crt` with `.sha256` files.

`uki` fails when `linux-garuda` and `linux-garuda-eac` differ in version. Kernel and systemd version files feed `garuda-uki` and `systemd-boot-garuda-signed` in [pkgbuilds](https://gitlab.com/garuda-linux/pkgbuilds) and are never overwritten.

Signing: add `SB_KEY`, `SB_CERT` and `SB_CA_CERT` as protected _File_ variables with environment scope `signing`. See [Building#Signing](building.md#signing). Without them, builds are unsigned.

Every image and UKI has a `.sha256` and a `.sha256.sigstore.json` next to it, signed by `ci/cosign-blob.sh`. See [ISO artifacts](#iso-artifacts) for verification.

Delete old duplicates under _Deploy > Package registry_.

`garuda-distrobox:<version>` is written by the first build of a day. Later builds only move `latest`.

### Signature

The distrobox image is signed with [cosign](https://github.com/sigstore/cosign) in keyless mode. Verify:

```console
$ cosign verify \
    --certificate-identity "https://gitlab.com/garuda-linux/tools/image-builder//.gitlab-ci.yml@refs/heads/<default_branch>" \
    --certificate-oidc-issuer https://gitlab.com \
    registry.gitlab.com/garuda-linux/tools/image-builder/garuda-distrobox:latest
```

### Attestations

`publish:distrobox` attaches two keyless in-toto attestations:

- the SPDX SBOM (`--type spdxjson`), see [Building#SBOM](building.md#sbom)
- SLSA v1 provenance (`--type slsaprovenance1`) from `ci/provenance.py`

```console
$ cosign verify-attestation --type slsaprovenance1 \
    --certificate-identity "https://gitlab.com/garuda-linux/tools/image-builder//.gitlab-ci.yml@refs/heads/<default_branch>" \
    --certificate-oidc-issuer https://gitlab.com \
    registry.gitlab.com/garuda-linux/tools/image-builder/garuda-distrobox:latest
```

Use `--type spdxjson` for the SBOM. Job artifacts get GitLab's own provenance (`artifacts-metadata.json`) via `RUNNER_GENERATE_ARTIFACTS_METADATA`.

### ISO artifacts

ISO job artifacts: `garuda-<edition>.iso.manifest`, `.changes`, SBOM, `.sha256` and signature.

`ci/publish-iso.sh` copies ISO, checksum, signature, manifest and SBOM to `https://image-builder.garudalinux.org/<edition>/<kind>/`:

| `<kind>`  | Pipeline           | Kept                   |
| --------- | ------------------ | ---------------------- |
| `latest`  | the default branch | until the next push    |
| `release` | a date tag         | until the next release |

A failed signature (`<iso>.sha256.sigstore.json`) publishes nothing. Verify a release ISO:

```console
$ cosign verify-blob --bundle garuda-mokka-linux-garuda-<date>.iso.sha256.sigstore.json \
    --certificate-identity "https://gitlab.com/garuda-linux/tools/image-builder//.gitlab-ci.yml@refs/tags/<date>" \
    --certificate-oidc-issuer https://gitlab.com \
    garuda-mokka-linux-garuda-<date>.iso.sha256
$ sha256sum -c garuda-mokka-linux-garuda-<date>.iso.sha256
```

A latest ISO has `@refs/heads/<default_branch>` instead.

- A release ISO is named after its tag, for example `garuda-mokka-linux-garuda-20261201.iso`.
- `hope-nix-privileged` mounts `/data/iso/image-builder` as `/publish/iso` (`dockerExtraVolumes` in infra-nix).

### Mirrors

`mirror:<edition>` copies `/publish/iso/<edition>/release/` with `ci/mirror-iso.sh` to the targets of the `?r2=1` and `?sourceforge=1` redirects:

| Target      | Path                                                                                              | Tool             |
| ----------- | ------------------------------------------------------------------------------------------------- | ---------------- |
| R2          | `r2:/mirror/iso/image-builder/<edition>/release/`                                                 | `rclone sync`    |
| SourceForge | `garuda-team@frs.sourceforge.net:/home/frs/project/garuda-linux/image-builder/<edition>/release/` | `rsync --delete` |

It runs on date tags after `publish:<edition>`, and manually on the default branch. It is `allow_failure`.

CI/CD variables, _File_, masked and protected. A target without its variable is skipped:

| Variable              | Content                                                                          |
| --------------------- | -------------------------------------------------------------------------------- |
| `R2_RCLONE_CONFIG`    | the rclone config with the `r2` remote, sops `cloudflare/r2_rclone` of infra-nix |
| `SOURCEFORGE_SSH_KEY` | the private key of `garuda-team`, sops `keypairs/ssh_team/private` of infra-nix  |

Upload fails after a SourceForge host key change: update `ci/sourceforge-known-hosts` from the [fingerprints](https://sourceforge.net/p/forge/documentation/SSH%20Key%20Fingerprints/).

Test with a default-branch web pipeline with `editions` and:

| Input            | Test value             | Default         |
| ---------------- | ---------------------- | --------------- |
| `mirror_kind`    | `latest`               | `release`       |
| `mirror_root`    | `image-builder-test`   | `image-builder` |
| `mirror_dry_run` | `true` for a first run | `false`         |

### Telegram

`notify` runs once per ISO child pipeline, after every `publish:<edition>`. `ci/notify-telegram.sh` sends one message to the Telegram group with the links of the published ISOs, `latest` and `release`. Failed editions are not in the message. Without a published ISO, it sends nothing.

It is `allow_failure`. After a retry of `publish:<edition>`, retry `notify` too. The new message lists every published ISO of the pipeline.

CI/CD variables, masked and protected, from `terraform/stacks/gitlab/data/automation.nix` of infra-nix. Without them, there is no `notify` job:

| Variable             | Content                                 |
| -------------------- | --------------------------------------- |
| `TELEGRAM_BOT_TOKEN` | the token of a bot that is in the group |
| `TELEGRAM_CHAT_ID`   | the ID of the group                     |

### Torrent

`ci/publish-iso.sh` writes `<iso>.torrent` for release ISOs with _mktorrent_:

- 4 MiB pieces
- trackers `tracker.opentrackr.org`, `open.stealth.si`, `tracker.torrent.eu.org` and `open.demonii.com`
- web seeds R2, SourceForge and `image-builder.garudalinux.org`

## Known issues

- The pipeline creates no _zsync_ file.

## See also

- [Testing](testing.md)
- [GitLab CI/CD YAML reference](https://docs.gitlab.com/ci/yaml/)
- [GitLab downstream pipelines](https://docs.gitlab.com/ci/pipelines/downstream_pipelines/)
- [cosign keyless signing](https://docs.sigstore.dev/cosign/signing/overview/)
