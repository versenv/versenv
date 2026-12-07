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

if [[ "${failures}" -gt 0 ]]; then
  echo "${failures} failure(s)" >&2
  exit 1
fi
echo "PASS: tests/update_test.sh" >&2
