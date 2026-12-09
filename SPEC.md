# versenv specification

This document records the design decisions of versenv. The comments in the code describe the details.

## Scripts

- Each script in `bin/` wraps one program and has these parts:
  - `# versenv unique`: what differs between programs, such as URLs and how to install.
  - The log.sh block, identical in every script.
  - `# versenv common` and everything after it, identical in every script. `tests/common_section_test.sh` checks this.
- A change to the common part goes into every script at once. The unique section stays as small as possible and grows only for safety or robustness.
- The scripts run on bash 3.2 (macOS) and later, with GNU or BSD tools.

## Checksum verification

### Why

- A script downloads a program and runs it. A script that trusts upstream runs whatever upstream serves, even after the distribution or its signing key is compromised.
- In December 2026, credentials of HashiCorp's release automation were reported stolen (`issues/completed/2026-12-08-01-24-feat-verify-checksum-of-downloaded-binaries.md`). A release signed with a stolen key passes signature verification, so a signature alone does not protect users.
- So a script runs only what matches a checksum recorded in this repository, and runs a new version only after it has been public for a while.

### Trust model

- The checksum table embedded in each script is the trust root on the user's machine. At run time, a script trusts upstream data only through a file whose sha256 the table pins.
- A version enters a table only through a pull request that a maintainer reviews. `checksums/update.sh` prepares it:
  - It records only stable versions (`MAJOR.MINOR.PATCH`, or `MAJOR.MINOR` for a tool that tags so) that upstream published at least `CHECKSUMS_ADMIT_DAYS` days (default: 7) ago.
  - It verifies the upstream signature, where upstream signs its releases, against a public key committed in `checksums/keys/`.
  - It never rewrites a recorded row. When upstream no longer matches a row, it fails so that a maintainer investigates.
- The cooldown narrows the window in which a malicious release from a compromised pipeline reaches users: such releases are usually found and pulled within days. It does not help against a compromise that nobody notices.

### Data

- `checksums/<tool>.tsv` holds every recorded stable version as `<version>\t<published epoch>\t<published at>\t<sha256>[\t<sha256>...]`, sorted by version. It is the full history; users copy checksums of old versions from it.
- `bin/<tool>` embeds the latest 100 rows as `<version> <published epoch> <sha256> [<sha256>...]` between `# BEGIN versenv checksums` and `# END versenv checksums`. `checksums/update.sh` generates the block, and `checksums/update.sh --check` checks that it matches the tsv. The limit keeps the scripts from growing without bound.
- The published time is the latest `Last-Modified` time of the pinned files when the row was first recorded. For `aws`, whose source archive GitHub generates on each request without `Last-Modified`, it is that of the installer that AWS publishes for the same version (`awscli-exe-linux-x86_64-<version>.zip`). The upstream storage sets it on upload, so a re-upload can make a version look newer but never older. GitHub reports a time in December 2021 for many release files uploaded before then, which only makes those versions look newer.
- A row with more than one sha256 accepts any of them. A maintainer adds one by hand when upstream legitimately replaces a file.

### What a table pins

- When upstream publishes a checksum file of `<sha256>  <file name>` lines, the table pins the sha256 of that file. The downloaded artifact must match its line, and the file must list the artifact exactly once. One sha256 then covers every OS and architecture.
- Otherwise, the table pins the artifacts themselves, one sha256 for each OS and architecture in the same row. `checksums/update.sh` reads each sha256 from the checksum file that upstream publishes next to the artifact, or computes it from the artifact it downloads. In the latter case nothing upstream vouches for the sha256: the table records what upstream served when the row was recorded, after the admission period.
- The tables cover `darwin` and `linux` on `x86_64` and `arm64`.
- `terraform` and `packer` pin `<tool>_<version>_SHA256SUMS`, which HashiCorp signs with the key `C874011F0AB405110D02105534365D9472D7468F`.

### Run time

1. Resolve the version from `<TOOL>_VERSION`. Unset, `latest` or `stable` selects the latest version in the table that has passed the cooldown. The version must match `^[0-9A-Za-z][0-9A-Za-z._+-]*$`, because it becomes part of a path and a URL.
2. Decide which sha256 digests the pinned file may have:
   - A version in the table: those in its row. `<TOOL>_CHECKSUM`, when set, must not contradict them.
   - A version outside the table: `<TOOL>_CHECKSUM`, sha256 digests separated by spaces. Without it, the script fails.
   - Nothing skips verification.
3. Refuse a version whose published time in the table is not a number, before arithmetic evaluates it. Refuse a version in the table that was published less than `VERSENV_COOLDOWN_DAYS` days (default: 7) ago, even when `<TOOL>_VERSION` names it. A version outside the table has no published time, so a version given by `<TOOL>_CHECKSUM` is not subject to the cooldown; whoever sets it takes that responsibility.
4. Use the cache when `<cache>/<tool>/<version>/verified` holds one of the allowed digests. Otherwise remove the cached version, download and verify the pinned file, download and verify the artifact, install it, and write `verified`. So a cache from before verification existed, or one whose digest the table no longer allows, is downloaded and verified again.
5. Run the program.

`versenv stables` prints the versions in the table that have passed the cooldown. `versenv versions` prints the versions upstream, verified or not.

### Contract of the unique section

Every script defines:

- `ProgramChecksums`: prints the table. `checksums/update.sh` generates it.
- `ProgramDownloadURL <version>`: prints the URL of the artifact for this OS and architecture.
- `ProgramInstall <file>`: installs the verified artifact so that `${prog_version_exe}` exists.
- `ProgramChecksumFileURL <version>` (optional): prints the URL of the upstream checksum file to pin.
- `ProgramExec <args>...` (optional): runs the program instead of the default `exec`.

`checksums/update.sh` sources the script in a subshell and calls `ProgramDownloadURL` and `ProgramChecksumFileURL` once for each OS and architecture with `uname` replaced, so they must take the OS and architecture from `uname -s` and `uname -m` only.

### Updating the tables

- `checksums/update.sh` considers the upstream versions newer than the oldest recorded one, or every upstream version when the tsv has no row. For a tool whose artifacts it downloads, it considers only the latest 100 versions then.
- It skips a version that has no artifact upstream, such as a tag without a release or a release that lacks the files that `bin/<tool>` names. When such a version is newer than every recorded one, upstream has probably renamed its files: it updates the other versions and tools, and then exits with 3 so that a maintainer fixes `bin/<tool>`.
- It checks the recorded rows against upstream again on every run, except for a tool whose artifacts it downloads, because that would download every artifact every week.
- It writes the tsv after each recorded version, so a failure keeps what it has recorded.
- `.github/workflows/update-checksums.yml` runs `checksums/update.sh` every week and on demand, runs the tests, and opens or updates a pull request from `feature/update-checksums`. It never merges. When `checksums/update.sh` exits with 3, the workflow still opens the pull request, and then fails.
- Before merging, a maintainer checks that each new version is a genuine release: the upstream release notes and announcements, and no report of an incident.
- A GitHub App opens the pull request, because a pull request that `GITHUB_TOKEN` opens does not trigger other workflows, and the checks would not run on it. The App has write access to Contents and Pull requests, and is installed only on this repository. Its client ID and private key are the secrets `UPDATE_CHECKSUMS_APP_CLIENT_ID` and `UPDATE_CHECKSUMS_APP_PRIVATE_KEY` of the environment `update-checksums`, which only `main` can use. The workflow runs `checksums/update.sh` and the tests in a job without secrets, because a secret that any step of a job uses reaches the runner when the job starts. That job passes its changes as a patch to a second job, which alone uses the environment: it applies the patch, refuses one that changes files outside `checksums/` and `bin/`, and executes nothing from the first job.

### The HashiCorp key and the initial tables

- `checksums/keys/hashicorp.asc` is a copy of https://www.hashicorp.com/.well-known/pgp-key.txt . It is byte-identical to the Wayback Machine snapshot of 2026-09-10, taken before the incident.
- The initial tables were checked against records that an attacker holding HashiCorp's credentials could not have changed: the `Last-Modified` times of the upstream files (none on or after 2026-12-05), artifacts downloaded before the incident, and the checksums that Scoop recorded before the incident. Signature dates and commits in HashiCorp's own repositories only corroborate them, because whoever holds the key or the token chooses those. The issue file has the details.

## Updating the scripts

- `install.sh` and `versenv self-update` download `bin/<tool>` from the latest commit of this repository (`https://raw.githubusercontent.com/versenv/versenv/HEAD/bin/<tool>`) and do not verify it. Whoever controls this repository or the GitHub account that maintains it can change what they download.
- Users keep the scripts in their repositories, so a script changes on a user's machine only when the user updates it and commits the change. The review of that change is the defense, and `versenv self-update` makes it practical:
  - It prints the diff of the code apart from that of the checksum table, which changes every week, and warns when the code changed.
  - The table is the lines of the here-document between `# BEGIN versenv checksums` and `# END versenv checksums`. Every other line, including the lines that open and close the here-document, is code. The here-document ends at the first line that is exactly `EOF`, as in bash, so no line of the table can hide code.
  - It lists the versions that the table added and removed, and warns when the checksums of a recorded version changed.
  - It refuses a table with a row other than `<version> <published epoch> <sha256>...`, because the report names only the versions, and the script evaluates the published epoch in arithmetic, where bash runs command substitutions.
  - It refuses a download that is not a versenv script of the same program: the first line must be `#!/usr/bin/env bash`, and the script must have the line `exe_filename=<tool>`, the line `# versenv common`, and exactly one table.
  - It downloads into a directory that `mktemp -d` creates, and writes the new script next to the old one before it renames it, so a failed or interrupted update leaves the old script in place. `install.sh` writes each script in the same way.
- The first install trusts GitHub and this repository, and so does the first `self-update` of a script from before this design.
- Not covered: a user who commits an update without reading it, an update that is merged automatically, and a script run right after the one-liner that downloads it.
- Signing the code part of each script with a key outside GitHub would cover a compromise of this repository without the user's review. It needs a key that the maintainer keeps and a signature for each change of the code, so it is left for later. The code and the table are already separated, so a signature can cover the code alone and leave the weekly table updates automatic. `issues/completed/2026-12-08-01-24-fix-verify-versenv-scripts-on-install-and-self-update.md` records the options and the decision, and `issues/2026-12-08-07-42-feat-sign-the-code-of-versenv-scripts.md` tracks the signature.
