<!-- markdownlint-disable MD013 -->
# [`versenv`](https://github.com/versenv/versenv) - Pin and verify the versions of CLI tools per repository

[![license](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
[![sh-test](https://github.com/versenv/versenv/actions/workflows/sh-test.yml/badge.svg?branch=main&event=push)](https://github.com/versenv/versenv/actions/workflows/sh-test.yml?query=branch%3Amain)
[![shellcheck](https://github.com/versenv/versenv/actions/workflows/shellcheck.yml/badge.svg?branch=main&event=push)](https://github.com/versenv/versenv/actions/workflows/shellcheck.yml?query=branch%3Amain)

`versenv` is a set of bash scripts, one for each CLI tool such as kubectl, Terraform and Helm. Commit the scripts to your repository and set `<TOOL>_VERSION`: each script downloads that version, verifies it against a sha256 recorded in this repository, and runs it as the tool itself.

Are you suffering from any of these problems?

- Each project needs its own version of kubectl.
- Your team members have different versions of kubectl installed.
- You have to explain to each person how to install the right version of kubectl.
- Even if you explain it, they don't always install the right version.
- You have the same problems with terraform, packer, etc.

If so, `versenv` solves them.

## Supported tools

| category                   | scripts                                                                                                                                                                                                                                                                |
|:---------------------------|:-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Infrastructure as code     | [`terraform`](https://www.terraform.io/), [`tflint`](https://github.com/terraform-linters/tflint), [`packer`](https://www.packer.io/)                                                                                                                                  |
| Kubernetes and cloud       | [`kubectl`](https://kubernetes.io/docs/reference/kubectl/), [`helm`](https://github.com/helm/helm), [`stern`](https://github.com/stern/stern), [`eksctl`](https://github.com/eksctl-io/eksctl), [`aws`](https://github.com/aws/aws-cli/tree/v2)                     |
| Secrets and security       | [`sops`](https://github.com/getsops/sops), [`gitleaks`](https://github.com/gitleaks/gitleaks)                                                                                                                                                                         |
| Protocol Buffers           | [`buf`](https://github.com/bufbuild/buf), [`protoc`](https://github.com/protocolbuffers/protobuf)                                                                                                                                                                     |
| Databases                  | [`migrate`](https://github.com/golang-migrate/migrate), [`hammer`](https://github.com/daichirata/hammer), [`ddlctl`](https://github.com/hakadoriya/ddlctl)                                                                                                            |
| Go                         | [`golangci-lint`](https://github.com/golangci/golangci-lint), [`goreleaser`](https://github.com/goreleaser/goreleaser), [`arcgen`](https://github.com/kunitsucom/arcgen)                                                                                              |
| Developer tools            | [`direnv`](https://github.com/direnv/direnv), [`fzf`](https://github.com/junegunn/fzf), [`ghq`](https://github.com/x-motemen/ghq), [`sccache`](https://github.com/mozilla/sccache), [`typos`](https://github.com/crate-ci/typos)                                     |

Each name links to the upstream project. The scripts are in [`bin/`](/bin).

## HOW TO USE

Download a script, for example `kubectl`, into your repository:

```console
$ curl --tlsv1.2 -#fLR https://raw.githubusercontent.com/versenv/versenv/HEAD/bin/kubectl -o ./kubectl && chmod +x ./kubectl
########################################################################################## 100.0%
```

Replace `kubectl` with any script in [Supported tools](#supported-tools), or install several at once with [`install.sh`](#installsh).

Set `<TOOL>_VERSION` and run the script. `<TOOL>` is the name of the script in upper case, with `-` replaced by `_`, such as `KUBECTL_VERSION` or `GOLANGCI_LINT_VERSION`.

```console
$ # Automatically downloads the specified version, verifies it against the checksum table in the script, and executes it.
$ KUBECTL_VERSION=1.37.3 ./kubectl version --client
2026-12-08T06:40:39+09:00 [   NOTICE] Download https://dl.k8s.io/release/v1.37.3/bin/darwin/arm64/kubectl
2026-12-08T06:40:39+09:00 [     INFO] $ curl --tlsv1.2 --connect-timeout 2 --progress-bar -fLR https://dl.k8s.io/release/v1.37.3/bin/darwin/arm64/kubectl -o /Users/dummy/.cache/versenv/kubectl/1.37.3/tmp/verify.XXXXXX/pinned.kubectl
######################################################################## 100.0%
2026-12-08T06:40:51+09:00 [   NOTICE] Verified https://dl.k8s.io/release/v1.37.3/bin/darwin/arm64/kubectl (sha256 7ac1234e7731e902e5ab2153e2ed29bbe7abddd7b0be5ffd94afb7df47da8f27)
2026-12-08T06:40:51+09:00 [     INFO] $ mv -f /Users/dummy/.cache/versenv/kubectl/1.37.3/tmp/verify.XXXXXX/pinned.kubectl /Users/dummy/.cache/versenv/kubectl/1.37.3/tmp/verify.XXXXXX/kubectl
2026-12-08T06:40:51+09:00 [   NOTICE] Install /Users/dummy/.cache/versenv/kubectl/1.37.3/tmp/verify.XXXXXX/kubectl to /Users/dummy/.cache/versenv/kubectl/1.37.3
2026-12-08T06:40:51+09:00 [     INFO] $ chmod +x /Users/dummy/.cache/versenv/kubectl/1.37.3/tmp/verify.XXXXXX/kubectl
2026-12-08T06:40:51+09:00 [     INFO] $ mv -f /Users/dummy/.cache/versenv/kubectl/1.37.3/tmp/verify.XXXXXX/kubectl /Users/dummy/.cache/versenv/kubectl/1.37.3/bin/kubectl
Client Version: v1.37.3
Kustomize Version: v5.8.1

$ # From the second time on, the downloaded executable file is used.
$ KUBECTL_VERSION=1.37.3 ./kubectl version --client
Client Version: v1.37.3
Kustomize Version: v5.8.1

$ # A version that is not in the checksum table of the script does not run.
$ KUBECTL_VERSION=1.23.5 ./kubectl version --client
2026-12-08T06:41:04+09:00 [    ERROR] kubectl 1.23.5 is not in the checksum table of this script. Update this script with 'kubectl versenv self-update', or set KUBECTL_CHECKSUM to the sha256 of https://dl.k8s.io/release/v1.23.5/bin/darwin/arm64/kubectl (copy it from checksums/kubectl.tsv in https://github.com/versenv/versenv if the version is there)
```

## Best Practices

Use `versenv` with [`direnv`](https://github.com/direnv/direnv). Put the scripts in a `bin` directory of your repository, set the versions in `.envrc`, and commit both. Everyone who works in the repository then runs the same versions.

```console
$ # Install the scripts into the bin directory at the root of the repository.
$ cd "$(git rev-parse --show-toplevel)"
$ curl --tlsv1.2 -fLRSs https://raw.githubusercontent.com/versenv/versenv/HEAD/install.sh | VERSENV_SCRIPTS=kubectl,terraform VERSENV_PATH=./bin bash

$ # Set the versions in .envrc.
$ cat <<'EOF' > .envrc
export PATH="$(git rev-parse --show-toplevel)/bin:$PATH"
export KUBECTL_VERSION=1.37.3
export TERRAFORM_VERSION=1.17.2
EOF
$ direnv allow .
direnv: loading ~/go/src/github.com/dummy/devops/.envrc
direnv: export +KUBECTL_VERSION +TERRAFORM_VERSION ~PATH

$ # Each command runs the version in .envrc.
$ kubectl version --client
Client Version: v1.37.3
Kustomize Version: v5.8.1
$ terraform version
Terraform v1.17.2
on darwin_arm64
```

## Features

### Switch versions per command

- Each script runs the version that `<TOOL>_VERSION` names, so a command can use another version than the one in `.envrc`.
  - e.g.

    ```console
    $ # Use v1.37.3
    $ KUBECTL_VERSION=1.37.3 kubectl version --client
    Client Version: v1.37.3
    Kustomize Version: v5.8.1

    $ # Use v1.36.7
    $ KUBECTL_VERSION=1.36.7 kubectl version --client
    Client Version: v1.36.7
    Kustomize Version: v5.8.1
    ```

### Checksum verification

- Every script verifies what it downloads before it runs it, and refuses anything that does not match.
  - Each script embeds a checksum table of the latest 100 stable versions. [`checksums/`](/checksums) has the full history.
  - Where upstream publishes one checksum file for every platform, such as HashiCorp's `<tool>_<version>_SHA256SUMS`, the table pins the sha256 of that file, and the download must match its line in that file. Otherwise, the table pins the download of each platform itself. `arcgen`, `ddlctl`, `direnv`, `ghq`, `protoc` and `typos` publish no checksum file, so their tables record what upstream served at least 7 days after the release. `aws` builds from the source archive of the tag: its table pins the archive in the same way, and the build installs the Python packages that the lock files in the archive pin by sha256.
  - A version runs only after `VERSENV_COOLDOWN_DAYS` days (default: 7) have passed since it was published, even when you name it.
  - Without `<TOOL>_VERSION`, or with `latest` or `stable`, the latest version in the table that has passed the cooldown runs.
  - A version outside the table runs only when `<TOOL>_CHECKSUM` is the sha256 of the file that the table would pin, such as `TERRAFORM_CHECKSUM` for the `SHA256SUMS` of `terraform`, or `KUBECTL_CHECKSUM` for the `kubectl` binary of your platform. Copy it from [`checksums/<tool>.tsv`](/checksums) if the version is there; otherwise, verify the release yourself first.
  - A weekly workflow opens a pull request that adds new versions, after checking their signatures where upstream signs them. Run [`versenv self-update`](#versenv-self-update) to get the latest table, and review what it prints.
  - `versenv stables` prints the versions in the table that have passed the cooldown. `versenv versions` prints every version upstream.
- [SPEC.md](/SPEC.md) describes the design.

| environment variable    | meaning                                                                                       |
|:------------------------|:----------------------------------------------------------------------------------------------|
| `<TOOL>_VERSION`        | Version to run. Unset, `latest` or `stable` selects the latest version that passed the cooldown |
| `<TOOL>_CHECKSUM`       | Space-separated sha256 digests of the pinned file of a version outside the table               |
| `VERSENV_COOLDOWN_DAYS` | Days that must pass after a version is published before it runs (default: 7)                  |

### `kubectl`, `helm`, `stern`

- Enables switching of kubectl context with the environment variable `KUBECTL_CONTEXT`.
  - e.g.

    ```console
    $ # Use context gke_dummy_us-central1_alpha
    $ KUBECTL_CONTEXT=gke_dummy_us-central1_alpha kubectl get pods
    2022-04-10T16:01:24+09:00 [     INFO] $ kubectl --context=gke_dummy_us-central1_alpha get pods
    NAME                    READY   STATUS    RESTARTS   AGE
    alpha-ffffffffff-fffff  1/1     Running   0          11m

    $ # Use context gke_dummy_us-central1_bravo
    $ KUBECTL_CONTEXT=gke_dummy_us-central1_bravo kubectl get pods
    2022-04-10T16:01:45+09:00 [     INFO] $ kubectl --context=gke_dummy_us-central1_bravo get pods
    NAME                    READY   STATUS    RESTARTS   AGE
    bravo-ffffffffff-fffff  1/1     Running   0          2m
    ```

## Other

### `install.sh`

- You can run `install.sh` to install a set of versenv scripts to `VERSENV_PATH` directory at once:

  ```bash
  curl --tlsv1.2 -fLRSs https://raw.githubusercontent.com/versenv/versenv/HEAD/install.sh | VERSENV_PATH=./bin bash
  ```

- If you set `VERSENV_SCRIPTS`, you can install only the scripts you choose.

  - e.g.

    ```console
    $ curl --tlsv1.2 -fLRSs https://raw.githubusercontent.com/versenv/versenv/HEAD/install.sh | VERSENV_SCRIPTS=kubectl,terraform VERSENV_PATH=./bin bash
    2026-12-08T11:01:19+09:00 [   NOTICE] Start downloading versenv scripts (kubectl terraform) to ./bin
    2026-12-08T11:01:19+09:00 [     INFO] $ mkdir -p ./bin
    2026-12-08T11:01:19+09:00 [     INFO] $ curl --tlsv1.2 --connect-timeout 2 --progress-bar -fLR https://raw.githubusercontent.com/versenv/versenv/HEAD/bin/kubectl -o ./bin/.kubectl.XXXXXX
    ######################################################################## 100.0%
    2026-12-08T11:01:20+09:00 [     INFO] $ curl --tlsv1.2 --connect-timeout 2 --progress-bar -fLR https://raw.githubusercontent.com/versenv/versenv/HEAD/bin/terraform -o ./bin/.terraform.XXXXXX
    ######################################################################## 100.0%
    2026-12-08T11:01:21+09:00 [   NOTICE] Complete!
    ```

### `versenv self-update`

- `<tool> versenv self-update` replaces the script with the latest one in this repository:

  ```console
  $ ./bin/terraform versenv self-update
  ```

- versenv does not verify the scripts themselves. Commit them to your repository, and review each update before you commit it, as you review any other change to your code. `self-update` makes that review practical:
  - It prints the diff of the code apart from the checksum table, and warns when the code changed. The code rarely changes, while the table changes every week.
  - It lists the versions that the table added and removed, and warns when the checksums of a recorded version changed. A recorded row changes only when upstream replaces a file, so find out why before you commit it.
  - It refuses a download that is not a versenv script of the same program, or whose table has a row other than `<version> <published epoch> <sha256>...`, and replaces the script only after the download completes.
- `install.sh` and the one-liners above download the scripts from the latest commit of this repository, so the first install trusts GitHub and this repository. Read the scripts before you commit them.
