#!/usr/bin/env bash
# tests/update_test.sh tests checksums/update.sh offline.
# The upstream is a file:// tree built from the signed fixtures in tests/fixtures/hashicorp,
# which tests/fixtures/hashicorp/generate.sh regenerates.
#
# Environment variables:
#   TEST_BASH  bash to run checksums/update.sh with (default: bash)
set -Eeu -o pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
fixtures="${repo_root:?}/tests/fixtures/hashicorp"
test_bash="${TEST_BASH:-bash}"
work=$(mktemp -d "${TMPDIR:-/tmp}/versenv-update-test.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
failures=0
case_name=""
# 2020-01-01T00:00:00Z
old_epoch=1577836800

Sha256() {
  if command -v sha256sum >/dev/null; then
    sha256sum "${1:?}" | awk '{print $1}'
  else
    shasum -a 256 "${1:?}" | awk '{print $1}'
  fi
}

Fail() {
  echo "FAIL: ${case_name}: $*" >&2
  echo "--- stderr" >&2
  cat "${work:?}/err" >&2 || true
  failures=$((failures + 1))
}

TestCase() {
  case_name="${1:?}"
  echo "--- ${case_name}" >&2
}

# Row <version> <sha256>...: prints a tsv row of a version published in 2020.
Row() {
  local row="${1:?}"$'\t'"${old_epoch:?}"$'\t'2020-01-01T00:00:00Z
  shift
  while [[ $# -gt 0 ]]; do
    row="${row}"$'\t'"${1:?}"
    shift
  done
  echo "${row}"
}

# ExpectTSV <tool> <row>...: checksums/<tool>.tsv must have exactly these rows.
ExpectTSV() {
  local tool="${1:?}" expected="${work:?}/expected.tsv"
  shift
  { printf '# version\tpublished_epoch\tpublished_at\tsha256...\n' && if [[ $# -gt 0 ]]; then printf '%s\n' "$@"; fi; } >"${expected:?}"
  if ! diff -u "${expected:?}" "${work:?}/repo/checksums/${tool:?}.tsv" >&2; then
    Fail "unexpected checksums/${tool:?}.tsv"
  fi
}

# Publish <version> [young]: puts a signed release in the upstream and lists it in the index.
# A release is published in 2020 unless "young" is given.
Publish() {
  local version="${1:?}" dir="${work:?}/upstream/terraform/${1:?}"
  mkdir -p "${dir:?}"
  cp "${fixtures:?}/terraform_${version:?}_SHA256SUMS" "${dir:?}/terraform_${version:?}_SHA256SUMS"
  cp "${fixtures:?}/terraform_${version:?}_SHA256SUMS.sig" "${dir:?}/terraform_${version:?}_SHA256SUMS.72D7468F.sig"
  if [[ "${2:-}" != young ]]; then
    TZ=UTC0 touch -t 202001010000 "${dir:?}/terraform_${version:?}_SHA256SUMS"
  fi
  echo "<a href=\"/terraform/${version:?}/\">terraform_${version:?}</a>" >>"${work:?}/upstream/terraform/index.html"
}

# Setup creates an empty repository and an upstream that lists only an unstable version.
Setup() {
  rm -rf "${work:?}/repo" "${work:?}/upstream" "${work:?}/summary.md"
  mkdir -p "${work:?}/repo/bin" "${work:?}/repo/checksums" "${work:?}/upstream/terraform"
  cp "${repo_root:?}/bin/terraform" "${work:?}/repo/bin/terraform"
  # Unstable versions are never recorded. This one has no files, so recording it would fail.
  echo '<a href="/terraform/1.2.0-rc1/">terraform_1.2.0-rc1</a>' >"${work:?}/upstream/terraform/index.html"
}

cat >"${work:?}/harness.sh" <<'EOF'
# Sources checksums/update.sh, points it to the test repository, upstream and keys, and runs it.
# shellcheck disable=SC1090
source "${VERSENV_TEST_UPDATE_SH:?}"
repo_root="${VERSENV_TEST_REPO:?}"
hashicorp_url="file://${VERSENV_TEST_UPSTREAM:?}"
hashicorp_key_file="${VERSENV_TEST_FIXTURES:?}/keys.asc"
hashicorp_fingerprint=$(cat "${VERSENV_TEST_FIXTURES:?}/fingerprint")
HashicorpIndexURL() { echo "file://${VERSENV_TEST_UPSTREAM:?}/${1:?}/index.html"; }
# The tool named "sidecar" takes the sha256 from the checksum file next to each artifact.
ScriptSidecarSuffix() { [[ "${1:?}" != sidecar ]] || echo .sha256; }
# The tool named "published" takes the published time from a file next to its artifacts, as aws does.
ScriptPublishedURL() { [[ "${1:?}" != published ]] || echo "file://${VERSENV_TEST_UPSTREAM:?}/published/${2:?}/published"; }
embed_count="${VERSENV_TEST_EMBED_COUNT:-100}"
Main "$@"
EOF

# Run [<name>=<value>...] -- <args>...: runs checksums/update.sh and sets "status".
Run() {
  local assignments=()
  while [[ "${1:?}" != -- ]]; do
    assignments+=("${1:?}")
    shift
  done
  shift
  status=0
  env -i PATH="${PATH:?}" HOME="${work:?}" TMPDIR="${work:?}" \
    VERSENV_TEST_UPDATE_SH="${repo_root:?}/checksums/update.sh" VERSENV_TEST_REPO="${work:?}/repo" \
    VERSENV_TEST_UPSTREAM="${work:?}/upstream" VERSENV_TEST_FIXTURES="${fixtures:?}" \
    CHECKSUMS_SUMMARY_FILE="${work:?}/summary.md" ${assignments[@]+"${assignments[@]}"} \
    "${test_bash:?}" "${work:?}/harness.sh" "$@" >"${work:?}/out" 2>"${work:?}/err" || status=$?
}

ExpectSuccess() {
  if [[ "${status}" -ne 0 ]]; then
    Fail "exit status ${status}, expected 0"
    return 1
  fi
}

# ExpectFailure <message>
ExpectFailure() {
  if [[ "${status}" -eq 0 ]]; then
    Fail "succeeded, expected a failure"
  elif ! grep -Fq -- "${1:?}" "${work:?}/err"; then
    Fail "stderr does not contain: ${1:?}"
  fi
}

# ExpectRows <row>...: the tsv must have exactly these rows, where a row is "<version>:<fixture>".
ExpectRows() {
  local spec expected="${work:?}/expected.tsv"
  printf '# version\tpublished_epoch\tpublished_at\tsha256...\n' >"${expected:?}"
  for spec in "$@"; do
    printf '%s\t%s\t%s\t%s\n' "${spec%%:*}" "${old_epoch:?}" 2020-01-01T00:00:00Z "$(Sha256 "${fixtures:?}/${spec#*:}")" >>"${expected:?}"
  done
  if ! diff -u "${expected:?}" "${work:?}/repo/checksums/terraform.tsv" >&2; then
    Fail "unexpected checksums/terraform.tsv"
  fi
}

# ExpectEmbedded <row>...: bin/terraform must embed exactly these rows, where a row is "<version>:<fixture>".
ExpectEmbedded() {
  local spec expected="${work:?}/expected.block" actual="${work:?}/actual.block"
  for spec in "$@"; do
    echo "${spec%%:*} ${old_epoch:?} $(Sha256 "${fixtures:?}/${spec#*:}")"
  done >"${expected:?}"
  awk '/^# BEGIN versenv checksums/ { inside = 1; next } /^# END versenv checksums/ { inside = 0 } inside' "${work:?}/repo/bin/terraform" |
    awk '!/^(ProgramChecksums\(\) \{|  cat <<.EOF.|EOF|\})$/' >"${actual:?}"
  if ! diff -u "${expected:?}" "${actual:?}" >&2; then
    Fail "unexpected table in bin/terraform"
  fi
}

v100=1.0.0:terraform_1.0.0_SHA256SUMS
v110=1.1.0:terraform_1.1.0_SHA256SUMS

TestCase "records the stable versions older than the admission period"
Setup
Publish 1.0.0
Publish 1.1.0 young
Run -- terraform
if ExpectSuccess; then
  ExpectRows "${v100}"
  ExpectEmbedded "${v100}"
  grep -Fq "skip terraform 1.1.0" "${work:?}/err" || Fail "1.1.0 was not skipped"
  if [[ "$(wc -l <"${work:?}/summary.md" | tr -d ' ')" != 1 ]] || ! grep -Fq "terraform 1.0.0" "${work:?}/summary.md"; then
    Fail "unexpected summary"
  fi
  # The rest of the script must not change.
  awk '/^# BEGIN versenv checksums/,/^# END versenv checksums/ { next } { print }' "${repo_root:?}/bin/terraform" >"${work:?}/expected.rest"
  awk '/^# BEGIN versenv checksums/,/^# END versenv checksums/ { next } { print }' "${work:?}/repo/bin/terraform" >"${work:?}/actual.rest"
  diff -u "${work:?}/expected.rest" "${work:?}/actual.rest" >&2 || Fail "changed outside the checksum block"
  [[ -x "${work:?}/repo/bin/terraform" ]] || Fail "bin/terraform lost its mode"
fi

TestCase "--check passes after an update"
Run -- --check terraform
ExpectSuccess || true

TestCase "a second run changes nothing"
cp "${work:?}/repo/checksums/terraform.tsv" "${work:?}/before.tsv"
cp "${work:?}/repo/bin/terraform" "${work:?}/before.script"
Run -- terraform
if ExpectSuccess; then
  cmp -s "${work:?}/before.tsv" "${work:?}/repo/checksums/terraform.tsv" || Fail "the tsv changed"
  cmp -s "${work:?}/before.script" "${work:?}/repo/bin/terraform" || Fail "bin/terraform changed"
fi

TestCase "records a version once it passes the admission period"
TZ=UTC0 touch -t 202001010000 "${work:?}/upstream/terraform/1.1.0/terraform_1.1.0_SHA256SUMS"
Run -- terraform
if ExpectSuccess; then
  ExpectRows "${v100}" "${v110}"
  ExpectEmbedded "${v100}" "${v110}"
fi

TestCase "embeds only the latest versions"
Run VERSENV_TEST_EMBED_COUNT=1 -- terraform
if ExpectSuccess; then
  ExpectRows "${v100}" "${v110}"
  ExpectEmbedded "${v110}"
fi

TestCase "CHECKSUMS_ADMIT_DAYS=0 records a version published now"
Setup
Publish 1.0.0 young
Run CHECKSUMS_ADMIT_DAYS=0 -- terraform
if ExpectSuccess; then
  grep -Fq "record terraform 1.0.0" "${work:?}/err" || Fail "1.0.0 was not recorded"
fi

TestCase "rejects an invalid CHECKSUMS_ADMIT_DAYS"
Run CHECKSUMS_ADMIT_DAYS=7d -- terraform
ExpectFailure "CHECKSUMS_ADMIT_DAYS must be"

TestCase "fails when upstream changes a recorded version"
Setup
Publish 1.0.0
Run -- terraform
ExpectSuccess || true
cp "${work:?}/repo/checksums/terraform.tsv" "${work:?}/before.tsv"
cp "${fixtures:?}/terraform_1.0.0_SHA256SUMS.mutated" "${work:?}/upstream/terraform/1.0.0/terraform_1.0.0_SHA256SUMS"
cp "${fixtures:?}/terraform_1.0.0_SHA256SUMS.mutated.sig" "${work:?}/upstream/terraform/1.0.0/terraform_1.0.0_SHA256SUMS.72D7468F.sig"
Run -- terraform
ExpectFailure "which checksums/terraform.tsv does not list"
cmp -s "${work:?}/before.tsv" "${work:?}/repo/checksums/terraform.tsv" || Fail "the tsv changed"

TestCase "fails on a bad signature"
Setup
Publish 1.0.0
Publish 0.8.0
Run -- terraform
ExpectFailure "bad signature"
ExpectRows

TestCase "fails on a signature by a key other than the trusted one"
Setup
Publish 0.9.0
Run -- terraform
ExpectFailure "not signed by"
ExpectRows

TestCase "fails without a signature"
Setup
Publish 1.0.0
rm "${work:?}/upstream/terraform/1.0.0/terraform_1.0.0_SHA256SUMS.72D7468F.sig"
Run -- terraform
ExpectFailure "failed to download"
ExpectRows

TestCase "fails when upstream has no stable version"
Setup
Run -- terraform
ExpectFailure "no stable version of terraform"

TestCase "--check fails when the embedded table differs from the tsv"
Setup
Publish 1.0.0
Run -- terraform
ExpectSuccess || true
sed 's/^1\.0\.0\t\([0-9]*\)\t\([^\t]*\)\t[0-9a-f]*$/1.0.0\t\1\t\2\t'"$(printf '%064d' 0)"'/' "${work:?}/repo/checksums/terraform.tsv" >"${work:?}/edited.tsv"
cp "${work:?}/edited.tsv" "${work:?}/repo/checksums/terraform.tsv"
Run -- --check terraform
ExpectFailure "does not match checksums/terraform.tsv"

TestCase "--check fails on a malformed tsv"
printf 'not a row\n' >>"${work:?}/repo/checksums/terraform.tsv"
Run -- --check terraform
ExpectFailure "invalid checksums/terraform.tsv"

# Tests of the Script provider. bin/<tool> is a minimal script whose upstream is a file:// tree:
#   <upstream>/<tool>/versions                      the output of SubcommandGetProgramVersions
#   <upstream>/<tool>/<version>/fake_<os>_<arch>.tar.gz
#   <upstream>/<tool>/<version>/fake_<os>_<arch>.tar.gz.sha256
#   <upstream>/<tool>/<version>/checksums.txt        bin/sums pins it with ProgramChecksumFileURL

# FakeScript <tool>: writes bin/<tool>. "sums" defines ProgramChecksumFileURL, and "unsupported" supports no platform.
FakeScript() {
  {
    cat <<'EOF'
#!/usr/bin/env bash
set -Eeu -o pipefail
EOF
    echo "exe_filename=${1:?}"
    cat <<'EOF'
env_key_version=FAKE_VERSION
git_url_prefix="https://example.com/fake/${exe_filename:?}"
SubcommandGetProgramVersions() { cat "${VERSENV_TEST_UPSTREAM:?}/${exe_filename:?}/versions"; }
ProgramDownloadURL() {
  local prog_os prog_arch
  prog_os=$(uname -s | tr '[:upper:]' '[:lower:]')
  case "$(uname -m)" in
  x86_64) prog_arch=amd64 ;;
  arm64 | aarch64) prog_arch=arm64 ;;
  esac
  [[ "${exe_filename:?}" != unsupported ]] || exit 1
  echo "file://${VERSENV_TEST_UPSTREAM:?}/${exe_filename:?}/${1:?}/fake_${prog_os:?}_${prog_arch:?}.tar.gz"
}
ProgramInstall() { :; }
EOF
    if [[ "${1:?}" = sums ]]; then
      # shellcheck disable=SC2016 # bin/sums expands it
      echo 'ProgramChecksumFileURL() { echo "file://${VERSENV_TEST_UPSTREAM:?}/${exe_filename:?}/${1:?}/checksums.txt"; }'
    fi
    echo "# BEGIN versenv checksums: generated by checksums/update.sh from checksums/${1:?}.tsv. Do not edit."
    printf '%s\n' 'ProgramChecksums() {' "  cat <<'EOF'" 'EOF' '}' '# END versenv checksums'
  } >"${work:?}/repo/bin/${1:?}"
  chmod +x "${work:?}/repo/bin/${1:?}"
}

# SetupScripts creates a repository with bin/sums, bin/sidecar, bin/download, bin/published and bin/unsupported, and an upstream
# that lists only an unstable version, which has no files.
SetupScripts() {
  local tool
  rm -rf "${work:?}/repo" "${work:?}/upstream" "${work:?}/summary.md"
  mkdir -p "${work:?}/repo/bin" "${work:?}/repo/checksums"
  for tool in sums sidecar download published unsupported; do
    FakeScript "${tool:?}"
    mkdir -p "${work:?}/upstream/${tool:?}"
    echo 2.0.0-rc1 >"${work:?}/upstream/${tool:?}/versions"
  done
}

# PublishFake <tool> <version> <old|young> <os>_<arch>...: puts the artifacts of the platforms, a checksum file
# next to each, and a checksum file that lists them all.
PublishFake() {
  local tool="${1:?}" version="${2:?}" age="${3:?}" dir="${work:?}/upstream/${1:?}/${2:?}" platform sum
  shift 3
  mkdir -p "${dir:?}"
  : >"${dir:?}/checksums.txt"
  for platform in "$@"; do
    echo "${tool:?} ${version:?} ${platform:?}" >"${dir:?}/fake_${platform:?}.tar.gz"
    sum=$(Sha256 "${dir:?}/fake_${platform:?}.tar.gz")
    echo "${sum:?}" >"${dir:?}/fake_${platform:?}.tar.gz.sha256"
    echo "${sum:?}  fake_${platform:?}.tar.gz" >>"${dir:?}/checksums.txt"
  done
  if [[ "${age:?}" = old ]]; then
    MakeOld "${dir:?}"/*
  fi
  echo "${version:?}" >>"${work:?}/upstream/${tool:?}/versions"
}

# MakeOld <file>...: dates the files to 2020-01-01, before the admission period.
MakeOld() { TZ=UTC0 touch -t 202001010000 "$@"; }

# ListVersion <tool> <version>: lists a version that has no files.
ListVersion() { echo "${2:?}" >>"${work:?}/upstream/${1:?}/versions"; }

# SumOf <tool> <version> <file>
SumOf() { Sha256 "${work:?}/upstream/${1:?}/${2:?}/${3:?}"; }

all_platforms="darwin_amd64 darwin_arm64 linux_amd64 linux_arm64"

TestCase "checksum file: records the sha256 of the checksum file of the stable versions older than the admission period"
SetupScripts
# shellcheck disable=SC2086
PublishFake sums 1.0.0 old ${all_platforms}
# shellcheck disable=SC2086
PublishFake sums 1.1.0 young ${all_platforms}
Run -- sums
if ExpectSuccess; then
  ExpectTSV sums "$(Row 1.0.0 "$(SumOf sums 1.0.0 checksums.txt)")"
  grep -Fq "skip sums 1.1.0" "${work:?}/err" || Fail "1.1.0 was not skipped"
  grep -Fxq -- "- sums 1.0.0 (published at 2020-01-01T00:00:00Z): https://example.com/fake/sums/releases/tag/v1.0.0" "${work:?}/summary.md" || Fail "unexpected summary"
  grep -Fxq "1.0.0 ${old_epoch:?} $(SumOf sums 1.0.0 checksums.txt)" "${work:?}/repo/bin/sums" || Fail "bin/sums does not embed 1.0.0"
fi

TestCase "checksum file: --check passes after an update, and a second run changes nothing"
cp "${work:?}/repo/checksums/sums.tsv" "${work:?}/before.tsv"
cp "${work:?}/repo/bin/sums" "${work:?}/before.script"
Run -- --check sums
ExpectSuccess || true
Run -- sums
if ExpectSuccess; then
  cmp -s "${work:?}/before.tsv" "${work:?}/repo/checksums/sums.tsv" || Fail "the tsv changed"
  cmp -s "${work:?}/before.script" "${work:?}/repo/bin/sums" || Fail "bin/sums changed"
fi

TestCase "checksum file: fails when upstream changes a recorded checksum file"
echo "$(printf '%064d' 0)  fake_windows_amd64.zip" >>"${work:?}/upstream/sums/1.0.0/checksums.txt"
Run -- sums
ExpectFailure "which checksums/sums.tsv does not list"
cmp -s "${work:?}/before.tsv" "${work:?}/repo/checksums/sums.tsv" || Fail "the tsv changed"

TestCase "skips a version without an artifact that is older than the newest recorded version"
SetupScripts
PublishFake sums 1.0.0 old linux_amd64
ListVersion sums 1.1.0
PublishFake sums 1.2.0 old linux_amd64
Run -- sums
if ExpectSuccess; then
  ExpectTSV sums "$(Row 1.0.0 "$(SumOf sums 1.0.0 checksums.txt)")" "$(Row 1.2.0 "$(SumOf sums 1.2.0 checksums.txt)")"
  grep -Fq "skip sums 1.1.0: upstream has no artifact" "${work:?}/err" || Fail "1.1.0 was not skipped"
fi

TestCase "exits with 3 when a version newer than every recorded version has no artifact, after recording the others"
SetupScripts
PublishFake sums 1.0.0 old linux_amd64
ListVersion sums 1.1.0
Run -- sums
if [[ "${status}" -ne 3 ]]; then
  Fail "exit status ${status}, expected 3"
fi
grep -Fq "sums 1.1.0 is newer than 1.0.0" "${work:?}/err" || Fail "no error about 1.1.0"
ExpectTSV sums "$(Row 1.0.0 "$(SumOf sums 1.0.0 checksums.txt)")"
grep -Fxq "1.0.0 ${old_epoch:?} $(SumOf sums 1.0.0 checksums.txt)" "${work:?}/repo/bin/sums" || Fail "bin/sums does not embed 1.0.0"

TestCase "checksum file: a checksum file that lists no artifact of bin/<tool> counts as no artifact"
SetupScripts
PublishFake sums 1.0.0 old linux_amd64
sed 's/fake_linux_amd64/other_linux_amd64/' "${work:?}/upstream/sums/1.0.0/checksums.txt" >"${work:?}/renamed.txt"
cat "${work:?}/renamed.txt" >"${work:?}/upstream/sums/1.0.0/checksums.txt"
MakeOld "${work:?}/upstream/sums/1.0.0/checksums.txt"
Run -- sums
if [[ "${status}" -ne 3 ]]; then
  Fail "exit status ${status}, expected 3"
fi
grep -Fq "the checksum file lists no artifact that bin/sums downloads" "${work:?}/err" || Fail "no message about the checksum file"
ExpectTSV sums

TestCase "sidecar: records the sha256 of each platform from the checksum file next to it"
SetupScripts
PublishFake sidecar 1.0.0 old darwin_arm64 linux_amd64
Run -- sidecar
if ExpectSuccess; then
  ExpectTSV sidecar "$(Row 1.0.0 "$(SumOf sidecar 1.0.0 fake_darwin_arm64.tar.gz)" "$(SumOf sidecar 1.0.0 fake_linux_amd64.tar.gz)")"
fi

TestCase "sidecar: fails when upstream changes the sha256 of a recorded artifact"
printf '%064d\n' 0 >"${work:?}/upstream/sidecar/1.0.0/fake_linux_amd64.tar.gz.sha256"
Run -- sidecar
ExpectFailure "which checksums/sidecar.tsv does not list"

TestCase "sidecar: fails on a checksum file without a sha256"
SetupScripts
PublishFake sidecar 1.0.0 old linux_amd64
echo "not a digest" >"${work:?}/upstream/sidecar/1.0.0/fake_linux_amd64.tar.gz.sha256"
MakeOld "${work:?}/upstream/sidecar/1.0.0/fake_linux_amd64.tar.gz.sha256"
Run -- sidecar
ExpectFailure "no sha256 in"
ExpectTSV sidecar

TestCase "download: records the sha256 of each artifact of the latest embed_count versions"
SetupScripts
for version in 1.0.0 1.1.0 1.2.0; do
  PublishFake download "${version:?}" old darwin_amd64 linux_amd64
done
Run VERSENV_TEST_EMBED_COUNT=2 -- download
if ExpectSuccess; then
  ExpectTSV download \
    "$(Row 1.1.0 "$(SumOf download 1.1.0 fake_darwin_amd64.tar.gz)" "$(SumOf download 1.1.0 fake_linux_amd64.tar.gz)")" \
    "$(Row 1.2.0 "$(SumOf download 1.2.0 fake_darwin_amd64.tar.gz)" "$(SumOf download 1.2.0 fake_linux_amd64.tar.gz)")"
fi

TestCase "download: records new versions without checking the recorded rows again"
recorded_sum=$(SumOf download 1.1.0 fake_linux_amd64.tar.gz)
echo changed >"${work:?}/upstream/download/1.1.0/fake_linux_amd64.tar.gz"
PublishFake download 1.3.0 old linux_amd64
Run VERSENV_TEST_EMBED_COUNT=2 -- download
if ExpectSuccess; then
  ExpectTSV download \
    "$(Row 1.1.0 "$(SumOf download 1.1.0 fake_darwin_amd64.tar.gz)" "${recorded_sum:?}")" \
    "$(Row 1.2.0 "$(SumOf download 1.2.0 fake_darwin_amd64.tar.gz)" "$(SumOf download 1.2.0 fake_linux_amd64.tar.gz)")" \
    "$(Row 1.3.0 "$(SumOf download 1.3.0 fake_linux_amd64.tar.gz)")"
  grep -Fq "skip checking the recorded rows of download again" "${work:?}/err" || Fail "no message about skipping the check"
  # 1.0.0 is older than the oldest recorded version.
  if grep -Fq "download 1.0.0" "${work:?}/err"; then
    Fail "considered 1.0.0"
  fi
fi

TestCase "published: takes the published time from the file that ScriptPublishedURL names"
SetupScripts
# The artifacts of 1.0.0 are old, but the release is young. Those of 1.1.0 are young, but the release is old.
PublishFake published 1.0.0 old linux_amd64
: >"${work:?}/upstream/published/1.0.0/published"
PublishFake published 1.1.0 young linux_amd64
: >"${work:?}/upstream/published/1.1.0/published"
MakeOld "${work:?}/upstream/published/1.1.0/published"
# 1.2.0 has artifacts, but upstream has not released it.
PublishFake published 1.2.0 old linux_amd64
Run -- published
if [[ "${status}" -ne 3 ]]; then
  Fail "exit status ${status}, expected 3"
else
  ExpectTSV published "$(Row 1.1.0 "$(SumOf published 1.1.0 fake_linux_amd64.tar.gz)")"
  grep -Fq "skip published 1.0.0: published at" "${work:?}/err" || Fail "1.0.0 was not skipped as young"
  grep -Fq "skip published 1.2.0: upstream has no artifact for it" "${work:?}/err" || Fail "1.2.0 was not skipped as missing"
fi

TestCase "fails when bin/<tool> gives no download URL for any platform"
SetupScripts
PublishFake unsupported 1.0.0 old linux_amd64
Run -- unsupported
ExpectFailure "bin/unsupported gives no download URL of 1.0.0 for any platform"

TestCase "updates every tool that has a tsv when no tool is given"
SetupScripts
PublishFake sums 1.0.0 old linux_amd64
PublishFake sidecar 1.0.0 old linux_amd64
printf '# version\tpublished_epoch\tpublished_at\tsha256...\n' >"${work:?}/repo/checksums/sums.tsv"
Run --
if ExpectSuccess; then
  ExpectTSV sums "$(Row 1.0.0 "$(SumOf sums 1.0.0 checksums.txt)")"
  [[ ! -f "${work:?}/repo/checksums/sidecar.tsv" ]] || Fail "created checksums/sidecar.tsv"
fi

if [[ "${failures}" -gt 0 ]]; then
  echo "${failures} failure(s)" >&2
  exit 1
fi
echo "PASS: tests/update_test.sh" >&2
