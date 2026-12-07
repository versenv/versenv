#!/usr/bin/env bash
# tests/common_section_test.sh checks the invariants that the scripts in bin share:
#   - the "versenv common" section is identical in every script,
#   - every script has a checksum table, defines the functions that the table requires and has a tsv,
#   - each embedded checksum table matches its tsv.
set -Eeu -o pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/versenv-common-test.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
failures=0

Fail() {
  echo "FAIL: $*" >&2
  failures=$((failures + 1))
}

reference="${repo_root:?}/bin/terraform"
sed -n '/^# versenv common$/,$p' "${reference:?}" >"${work:?}/reference"
[[ -s "${work:?}/reference" ]] || Fail "bin/terraform has no versenv common section"
for script in "${repo_root:?}"/bin/*; do
  name=$(basename "${script:?}")
  sed -n '/^# versenv common$/,$p' "${script:?}" >"${work:?}/common"
  if ! cmp -s "${work:?}/reference" "${work:?}/common"; then
    diff -u "${work:?}/reference" "${work:?}/common" >&2 || true
    Fail "the versenv common section of bin/${name} differs from bin/terraform"
  fi
  # Every script verifies its download, so every script has a table.
  grep -q '^# BEGIN versenv checksums' "${script:?}" || Fail "bin/${name} has no checksum table"
  # shellcheck disable=SC2016
  bash -c 'source "$1" && declare -F ProgramChecksums ProgramDownloadURL ProgramInstall >/dev/null' _ "${script:?}" ||
    Fail "bin/${name} lacks ProgramChecksums, ProgramDownloadURL or ProgramInstall"
  [[ -f "${repo_root:?}/checksums/${name}.tsv" ]] || Fail "checksums/${name}.tsv does not exist"
done

"${repo_root:?}/checksums/update.sh" --check || Fail "checksums/update.sh --check"

if [[ "${failures}" -gt 0 ]]; then
  echo "${failures} failure(s)" >&2
  exit 1
fi
echo "PASS: tests/common_section_test.sh" >&2
