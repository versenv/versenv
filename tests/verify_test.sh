#!/usr/bin/env bash
# tests/verify_test.sh tests the checksum verification of the scripts that have a checksum table.
# It runs offline: the download URLs of each script point to file:// fixtures that this test builds.
#
# Usage: tests/verify_test.sh [<tool>...]  (default: packer terraform)
#
# Environment variables:
#   TEST_BASH  bash to run the scripts with (default: bash)
set -Eeu -o pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
test_bash="${TEST_BASH:-bash}"
work=$(mktemp -d "${TMPDIR:-/tmp}/versenv-verify-test.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
failures=0
tool=""
case_name=""
now=$(date +%s)
old=$((now - 30 * 86400))
young=$((now - 86400))

Sha256() {
  if command -v sha256sum >/dev/null; then
    sha256sum "${1:?}" | awk '{print $1}'
  else
    shasum -a 256 "${1:?}" | awk '{print $1}'
  fi
}

Fail() {
  echo "FAIL: ${tool} ${case_name}: $*" >&2
  echo "--- stdout" >&2
  cat "${work:?}/out" >&2 || true
  echo "--- stderr" >&2
  cat "${work:?}/err" >&2 || true
  failures=$((failures + 1))
}

TestCase() {
  case_name="${1:?}"
  echo "--- ${tool} ${case_name}" >&2
}

cat >"${work:?}/harness.sh" <<'EOF'
# Sources bin/<tool>, points its URLs to the fixtures and its table to a test table, and runs it.
# shellcheck disable=SC1090
source "${VERSENV_TEST_SCRIPT:?}"
eval "versenv_test_orig_$(declare -f ProgramDownloadURL)"
ProgramDownloadURL() { versenv_test_orig_ProgramDownloadURL "$@" | sed "s@^https://[^/]*@file://${VERSENV_TEST_FIXTURE:?}@"; }
if [[ "${VERSENV_TEST_ASSET_KIND:-}" = true ]]; then
  unset -f ProgramChecksumFileURL
else
  eval "versenv_test_orig_$(declare -f ProgramChecksumFileURL)"
  ProgramChecksumFileURL() { versenv_test_orig_ProgramChecksumFileURL "$@" | sed "s@^https://[^/]*@file://${VERSENV_TEST_FIXTURE:?}@"; }
fi
ProgramChecksums() { cat "${VERSENV_TEST_TABLE:?}"; }
Main "$@"
EOF

# Run [<name>=<value>...] -- <args>...: runs the script with only the given environment variables.
Run() {
  local assignments=()
  while [[ "${1:?}" != -- ]]; do
    assignments+=("${1:?}")
    shift
  done
  shift
  status=0
  env -i PATH="${PATH:?}" HOME="${work:?}/home" TMPDIR="${work:?}" XDG_CACHE_HOME="${work:?}/cache" \
    VERSENV_TEST_SCRIPT="${repo_root:?}/bin/${tool:?}" VERSENV_TEST_FIXTURE="${work:?}/fixture" VERSENV_TEST_TABLE="${work:?}/table" \
    ${assignments[@]+"${assignments[@]}"} \
    "${test_bash:?}" "${work:?}/harness.sh" "$@" >"${work:?}/out" 2>"${work:?}/err" </dev/null || status=$?
}

# Paths of the fixture and of the cache for a version.
ZipName() {
  # shellcheck disable=SC2016
  "${test_bash:?}" -c 'source "$1"; ProgramDownloadURL "$2"' _ "${repo_root:?}/bin/${tool:?}" "${1:?}" | sed 's@.*/@@'
}
ReleaseDir() { echo "${work:?}/fixture/${tool:?}/${1:?}"; }
SumsPath() { echo "$(ReleaseDir "${1:?}")/${tool:?}_${1:?}_SHA256SUMS"; }
ZipPath() { echo "$(ReleaseDir "${1:?}")/$(ZipName "${1:?}")"; }
ExePath() { echo "${work:?}/cache/versenv/${tool:?}/${1:?}/bin/${tool:?}"; }
MarkerPath() { echo "${work:?}/cache/versenv/${tool:?}/${1:?}/verified"; }

# MakeZip <version> <label> <path>: builds a zip of a fake program that prints "fake <tool> <label> <args>".
MakeZip() {
  local build="${work:?}/build"
  rm -rf "${build:?}"
  mkdir -p "${build:?}"
  # shellcheck disable=SC2016
  printf '#!/bin/sh\necho "fake %s %s $*"\n' "${tool:?}" "${2:?}" >"${build:?}/${tool:?}"
  chmod +x "${build:?}/${tool:?}"
  rm -f "${3:?}"
  (cd "${build:?}" && zip -q "${3:?}" "${tool:?}")
}

# WriteSums <version> [<times>]: writes SHA256SUMS that lists the zip <times> times (default: 1) among other files.
WriteSums() {
  local version="${1:?}" i zip
  zip=$(ZipPath "${version:?}")
  {
    echo "$(printf 'other' | Sha256 /dev/stdin)  ${tool:?}_${version:?}_windows_amd64.zip"
    for ((i = 0; i < ${2:-1}; i++)); do
      echo "$(Sha256 "${zip:?}")  $(basename "${zip:?}")"
    done
    echo "$(printf 'other' | Sha256 /dev/stdin)  ${tool:?}_${version:?}_$(basename "${zip:?}")"
  } >"$(SumsPath "${version:?}")"
}

# MakeRelease <version> [<times>]
MakeRelease() {
  mkdir -p "$(ReleaseDir "${1:?}")"
  MakeZip "${1:?}" "${1:?}" "$(ZipPath "${1:?}")"
  WriteSums "${1:?}" "${2:-1}"
}

# BuildPristine builds the upstream of the tool once:
#   0.8.0 old, SHA256SUMS lists the zip twice
#   0.9.0 old
#   1.0.0 old
#   1.1.0 published a day ago
#   2.0.0 not in the table
BuildPristine() {
  rm -rf "${work:?}/fixture" "${work:?}/pristine"
  MakeRelease 0.8.0 2
  MakeRelease 0.9.0
  MakeRelease 1.0.0
  MakeRelease 1.1.0
  MakeRelease 2.0.0
  {
    echo "0.8.0 ${old:?} $(Sha256 "$(SumsPath 0.8.0)")"
    echo "0.9.0 ${old:?} $(Sha256 "$(SumsPath 0.9.0)")"
    echo "1.0.0 ${old:?} $(Sha256 "$(SumsPath 1.0.0)")"
    echo "1.1.0 ${young:?} $(Sha256 "$(SumsPath 1.1.0)")"
  } >"${work:?}/fixture/table"
  mv "${work:?}/fixture" "${work:?}/pristine"
}

# Reset restores the upstream and the table, and empties the cache.
Reset() {
  rm -rf "${work:?}/fixture" "${work:?}/cache"
  cp -R "${work:?}/pristine" "${work:?}/fixture"
  cp "${work:?}/fixture/table" "${work:?}/table"
}

# TamperZip <version>: replaces the zip upstream with another program.
TamperZip() { MakeZip "${1:?}" "tampered" "$(ZipPath "${1:?}")"; }

# ExpectRan <version> [<args>]: the run succeeded, ran the program, and left a valid verification record.
ExpectRan() {
  local version="${1:?}" marker
  if [[ "${status}" -ne 0 ]]; then
    Fail "exit status ${status}, expected 0"
    return
  fi
  if [[ "$(cat "${work:?}/out")" != "fake ${tool:?} ${version:?} ${2:-hello}" ]]; then
    Fail "did not run ${tool:?} ${version:?}"
    return
  fi
  marker=$(MarkerPath "${version:?}")
  if [[ ! -f "${marker:?}" ]] || ! grep -Eqx '[0-9a-f]{64}' "${marker:?}"; then
    Fail "no valid verification record"
  fi
}

# ExpectRefused <version> <message>: the run failed with the message, ran nothing, and left nothing to run.
ExpectRefused() {
  local version="${1:?}"
  if [[ "${status}" -eq 0 ]]; then
    Fail "succeeded, expected a refusal"
  fi
  if ! grep -Fq -- "${2:?}" "${work:?}/err"; then
    Fail "stderr does not contain: ${2:?}"
  fi
  if grep -Fq "fake " "${work:?}/out"; then
    Fail "ran the program"
  fi
  if [[ -e "$(ExePath "${version:?}")" ]] || [[ -e "$(MarkerPath "${version:?}")" ]]; then
    Fail "left an executable or a verification record"
  fi
}

TestTool() {
  local v=TERRAFORM_VERSION c=TERRAFORM_CHECKSUM sums_100 sums_200
  v="$(echo "${tool:?}" | tr '[:lower:]-' '[:upper:]_')_VERSION"
  c="${v%_VERSION}_CHECKSUM"
  BuildPristine
  sums_100=$(Sha256 "${work:?}/pristine/${tool:?}/1.0.0/${tool:?}_1.0.0_SHA256SUMS")
  sums_200=$(Sha256 "${work:?}/pristine/${tool:?}/2.0.0/${tool:?}_2.0.0_SHA256SUMS")

  TestCase "installs and runs a version in the table"
  Reset
  Run "${v}=1.0.0" -- hello
  ExpectRan 1.0.0
  [[ "$(cat "$(MarkerPath 1.0.0)" 2>/dev/null)" = "${sums_100}" ]] || Fail "the verification record is not the sha256 of SHA256SUMS"

  TestCase "runs the cache without downloading"
  rm -rf "${work:?}/fixture/${tool:?}"
  Run "${v}=1.0.0" -- hello
  ExpectRan 1.0.0

  TestCase "unset version selects the latest version that has passed the cooldown"
  Reset
  Run -- hello
  ExpectRan 1.0.0
  Run "${v}=latest" -- hello
  ExpectRan 1.0.0
  Run "${v}=stable" -- hello
  ExpectRan 1.0.0

  TestCase "VERSENV_COOLDOWN_DAYS=0 selects the latest version in the table"
  Run VERSENV_COOLDOWN_DAYS=0 -- hello
  ExpectRan 1.1.0

  TestCase "stables lists the versions that have passed the cooldown"
  Run -- versenv stables
  [[ "${status}" -eq 0 ]] && [[ "$(cat "${work:?}/out")" = "$(printf '0.8.0\n0.9.0\n1.0.0')" ]] || Fail "unexpected stables"
  Run VERSENV_COOLDOWN_DAYS=0 -- versenv stables
  [[ "${status}" -eq 0 ]] && [[ "$(cat "${work:?}/out")" = "$(printf '0.8.0\n0.9.0\n1.0.0\n1.1.0')" ]] || Fail "unexpected stables with VERSENV_COOLDOWN_DAYS=0"

  TestCase "refuses a version in the cooldown"
  Reset
  Run "${v}=1.1.0" -- hello
  ExpectRefused 1.1.0 "was published less than 7 days ago"
  Run "${v}=1.1.0" VERSENV_COOLDOWN_DAYS=0 -- hello
  ExpectRan 1.1.0

  TestCase "refuses a published time that is not a number, without evaluating it"
  Reset
  # Arithmetic evaluation of a variable runs the command substitution in an array subscript of its value,
  # when the array is a variable that is set.
  awk -v p="PATH[\$(touch\${IFS}${work:?}/evaluated)]" '$1 == "1.0.0" { $2 = p } { print }' "${work:?}/fixture/table" >"${work:?}/table"
  Run "${v}=1.0.0" -- hello
  ExpectRefused 1.0.0 "has an invalid published time for 1.0.0"
  [[ ! -e "${work:?}/evaluated" ]] || Fail "evaluated the published time"

  TestCase "refuses an invalid VERSENV_COOLDOWN_DAYS"
  Reset
  Run "${v}=1.0.0" VERSENV_COOLDOWN_DAYS=7d -- hello
  ExpectRefused 1.0.0 "VERSENV_COOLDOWN_DAYS must be"
  Run VERSENV_COOLDOWN_DAYS=7d -- hello
  ExpectRefused 1.0.0 "VERSENV_COOLDOWN_DAYS must be"
  Run VERSENV_COOLDOWN_DAYS=7d -- versenv stables
  [[ "${status}" -ne 0 ]] || Fail "stables accepted an invalid VERSENV_COOLDOWN_DAYS"

  TestCase "refuses a version outside the table without a checksum"
  Reset
  Run "${v}=2.0.0" -- hello
  ExpectRefused 2.0.0 "is not in the checksum table"

  TestCase "runs a version outside the table that matches the checksum"
  Reset
  Run "${v}=2.0.0" "${c}=${sums_200}" -- hello
  ExpectRan 2.0.0
  Reset
  Run "${v}=2.0.0" "${c}=$(echo "${sums_200}" | tr '[:lower:]' '[:upper:]')" -- hello
  ExpectRan 2.0.0
  Reset
  Run "${v}=2.0.0" "${c}=${sums_100}  ${sums_200} " -- hello
  ExpectRan 2.0.0

  TestCase "refuses a version outside the table that does not match the checksum"
  Reset
  Run "${v}=2.0.0" "${c}=${sums_100}" -- hello
  ExpectRefused 2.0.0 "checksum mismatch"

  TestCase "refuses a malformed checksum"
  Reset
  Run "${v}=2.0.0" "${c}=${sums_200:0:63}" -- hello
  ExpectRefused 2.0.0 "must be sha256 hex digests"

  TestCase "refuses a checksum that contradicts the table"
  Reset
  Run "${v}=1.0.0" "${c}=${sums_200}" -- hello
  ExpectRefused 1.0.0 "does not match the checksum table"
  Run "${v}=1.0.0" "${c}=${sums_100}" -- hello
  ExpectRan 1.0.0

  TestCase "refuses a tampered zip"
  Reset
  TamperZip 1.0.0
  Run "${v}=1.0.0" -- hello
  ExpectRefused 1.0.0 "checksum mismatch"

  TestCase "refuses a tampered zip with a matching SHA256SUMS"
  Reset
  TamperZip 1.0.0
  WriteSums 1.0.0
  Run "${v}=1.0.0" -- hello
  ExpectRefused 1.0.0 "checksum mismatch"

  TestCase "refuses a SHA256SUMS that lists the zip twice"
  Reset
  Run "${v}=0.8.0" -- hello
  ExpectRefused 0.8.0 "exactly once"

  TestCase "verifies again a cache without a verification record"
  Reset
  Run "${v}=1.0.0" -- hello
  rm -f "$(MarkerPath 1.0.0)"
  Run "${v}=1.0.0" -- hello
  ExpectRan 1.0.0
  grep -Fq "has no valid verification record" "${work:?}/err" || Fail "no warning"
  echo garbage >"$(MarkerPath 1.0.0)"
  Run "${v}=1.0.0" -- hello
  ExpectRan 1.0.0

  TestCase "removes a cache without a verification record when upstream is tampered"
  Reset
  Run "${v}=1.0.0" -- hello
  rm -f "$(MarkerPath 1.0.0)"
  TamperZip 1.0.0
  Run "${v}=1.0.0" -- hello
  ExpectRefused 1.0.0 "checksum mismatch"

  TestCase "removes a cache whose checksum the table no longer lists"
  Reset
  Run "${v}=1.0.0" -- hello
  sed "s/${sums_100}/${sums_200}/" "${work:?}/fixture/table" >"${work:?}/table"
  Run "${v}=1.0.0" -- hello
  ExpectRefused 1.0.0 "checksum mismatch"

  TestCase "refuses an invalid version"
  Reset
  Run "${v}=../x" -- hello
  if [[ "${status}" -eq 0 ]] || ! grep -Fq "invalid version" "${work:?}/err" || [[ -e "${work:?}/cache/versenv/x" ]]; then
    Fail "accepted an invalid version"
  fi

  TestCase "pins the zip itself without ProgramChecksumFileURL"
  Reset
  echo "1.0.0 ${old:?} $(Sha256 "$(ZipPath 1.0.0)")" >"${work:?}/table"
  Run VERSENV_TEST_ASSET_KIND=true "${v}=1.0.0" -- hello
  ExpectRan 1.0.0
  rm -rf "${work:?}/cache"
  TamperZip 1.0.0
  Run VERSENV_TEST_ASSET_KIND=true "${v}=1.0.0" -- hello
  ExpectRefused 1.0.0 "checksum mismatch"
}

tools=("$@")
if [[ ${#tools[@]} -eq 0 ]]; then
  tools=(packer terraform)
fi
for tool in "${tools[@]}"; do
  TestTool
done

if [[ "${failures}" -gt 0 ]]; then
  echo "${failures} failure(s)" >&2
  exit 1
fi
echo "PASS: tests/verify_test.sh" >&2
