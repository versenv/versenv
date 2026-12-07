#!/usr/bin/env bash
# tests/self_update_test.sh tests "versenv self-update" and install.sh.
# It runs offline: a stub of curl in PATH serves https://<host>/<path> from a fixture directory.
#
# Environment variables:
#   TEST_BASH  bash to run the scripts with (default: bash)

# The awk programs are in single quotes on purpose.
# shellcheck disable=SC2016
set -Eeu -o pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
test_bash="${TEST_BASH:-bash}"
work=$(mktemp -d "${TMPDIR:-/tmp}/versenv-self-update-test.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
failures=0
case_name=""
tool=terraform
url_dir="raw.githubusercontent.com/versenv/versenv/HEAD/bin"

mkdir -p "${work:?}/stub"
cat >"${work:?}/stub/curl" <<'EOF'
#!/bin/sh
# Stub of curl: serves https://<host>/<path> from ${VERSENV_TEST_FIXTURE}/<host>/<path>.
# When only <path>.partial exists, it writes that file and fails as a transfer that broke off.
url=""
out=""
while [ "$#" -gt 0 ]; do
  case "$1" in
  -o)
    out="$2"
    shift
    ;;
  https://*) url="$1" ;;
  esac
  shift
done
src="${VERSENV_TEST_FIXTURE:?}/${url#https://}"
if [ ! -f "${src}" ] && [ -f "${src}.partial" ]; then
  if [ -n "${out}" ]; then cp "${src}.partial" "${out}"; else cat "${src}.partial"; fi
  echo "curl: (18) transfer closed with outstanding read data remaining" >&2
  exit 18
fi
if [ ! -f "${src}" ]; then
  echo "curl: (22) The requested URL returned error: 404" >&2
  exit 22
fi
if [ -n "${out}" ]; then cp "${src}" "${out}"; else cat "${src}"; fi
EOF
chmod +x "${work:?}/stub/curl"

Fail() {
  echo "FAIL: ${case_name}: $*" >&2
  echo "--- stdout" >&2
  cat "${work:?}/out" >&2 || true
  echo "--- stderr" >&2
  cat "${work:?}/err" >&2 || true
  failures=$((failures + 1))
}

# Names <dir>: prints the names of the files in the directory, sorted and separated by spaces.
Names() { (cd "${1:?}" && find . -mindepth 1 -maxdepth 1 | sed 's@^\./@@' | LC_ALL=C sort | tr '\n' ' '); }

# IsExecutable <file>: the file has mode 755, the mode of a new executable under umask 022.
IsExecutable() { [[ -n "$(find "${1:?}" -prune -perm 0755)" ]]; }

TestCase() {
  case_name="${1:?}"
  echo "--- ${case_name}" >&2
}

# Run <dir> [<name>=<value>...] -- <command>...: runs the command in the directory with the stub of curl,
# umask 022 and only the given environment variables. Its standard input is ${stdin} (default: /dev/null).
Run() {
  local dir="${1:?}"
  shift
  local assignments=()
  while [[ "${1:?}" != -- ]]; do
    assignments+=("${1:?}")
    shift
  done
  shift
  status=0
  (
    cd "${dir:?}" && umask 022 &&
      env -i PATH="${work:?}/stub:${PATH:?}" HOME="${work:?}/home" TMPDIR="${work:?}/tmp" VERSENV_TEST_FIXTURE="${work:?}/fixture" \
        ${assignments[@]+"${assignments[@]}"} "$@"
  ) >"${work:?}/out" 2>"${work:?}/err" <"${stdin:-/dev/null}" || status=$?
}

# Reset: the current script is bin/${tool}, and upstream serves nothing.
Reset() {
  rm -rf "${work:?}/repo" "${work:?}/fixture" "${work:?}/tmp" "${work:?}/new" "${work:?}/installed"
  mkdir -p "${work:?}/repo" "${work:?}/fixture/${url_dir:?}" "${work:?}/tmp"
  cp "${repo_root:?}/bin/${tool:?}" "${work:?}/before"
  cp "${work:?}/before" "${work:?}/repo/${tool:?}"
  chmod 755 "${work:?}/repo/${tool:?}"
}

# Serve <file> [<name>]: upstream serves the file as bin/<name> (default: ${tool}).
Serve() { cp "${1:?}" "${work:?}/fixture/${url_dir:?}/${2:-${tool:?}}"; }

# Variant <awk program>: writes ${work}/new, which is ${work}/before transformed by the program.
# The program sees "block" (in the versenv checksums block) and "heredoc" (in its here-document).
Variant() {
  awk "
    /^# BEGIN versenv checksums/ { block = 1 }
    /^# END versenv checksums\$/ { block = 0 }
    heredoc && \$0 == \"EOF\" { heredoc = 0 }
    ${1:?}
    block && !heredoc && \$0 == \"  cat <<'EOF'\" { heredoc = 1 }
  " "${work:?}/before" >"${work:?}/new"
}

FirstVersion() { Variant 'heredoc && !done { print $1; done = 1 }' && cat "${work:?}/new"; }

SelfUpdate() { Run "${work:?}/repo" -- "${test_bash:?}" "./${tool:?}" versenv self-update; }

ExpectUpdated() {
  if [[ "${status}" -ne 0 ]]; then
    Fail "exit status ${status}, expected 0"
  elif ! cmp -s "${work:?}/new" "${work:?}/repo/${tool:?}"; then
    Fail "the script is not the new one"
  elif ! IsExecutable "${work:?}/repo/${tool:?}"; then
    Fail "the mode of the script is not 755"
  fi
  ExpectNoLeftovers
}

ExpectRefused() {
  if [[ "${status}" -eq 0 ]]; then
    Fail "succeeded, expected a failure"
  elif ! cmp -s "${work:?}/before" "${work:?}/repo/${tool:?}"; then
    Fail "the script changed"
  fi
  ExpectErr "${1:?}"
  ExpectNoLeftovers
}

ExpectNoLeftovers() {
  if [[ "$(Names "${work:?}/repo")" != "${tool:?} " ]]; then
    Fail "files left next to the script: $(Names "${work:?}/repo")"
  fi
  if [[ -n "$(Names "${work:?}/tmp")" ]]; then
    Fail "files left in TMPDIR: $(Names "${work:?}/tmp")"
  fi
}

ExpectErr() { grep -qF -- "${1:?}" "${work:?}/err" || Fail "stderr lacks: ${1:?}"; }
ExpectNoErr() { ! grep -qF -- "${1:?}" "${work:?}/err" || Fail "stderr has: ${1:?}"; }
ExpectOut() { grep -qxF -- "${1:?}" "${work:?}/out" || Fail "stdout lacks the line: ${1:?}"; }
ExpectNoOut() { [[ ! -s "${work:?}/out" ]] || Fail "stdout is not empty"; }

code_changed="The code of ./${tool} changed. Review the diff above before you commit it"
code_unchanged="The code of ./${tool} is unchanged."
sha_a=$(printf 'a%.0s' {1..64})

TestCase "the same script"
Reset
cp "${work:?}/before" "${work:?}/new"
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectNoOut
ExpectErr "${code_unchanged}"
ExpectErr "The checksum table is unchanged."
ExpectNoErr "WARN"

TestCase "a new table"
Reset
first=$(FirstVersion)
Variant 'heredoc && $1 == "'"${first}"'" { next } block && heredoc == 0 && $0 == "EOF" && !added { print "99.0.0 1000000000 '"${sha_a}"'"; added = 1 } { print }'
# Variant turns "heredoc" to 0 on the line EOF before the program runs, so the new row goes before EOF.
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectNoOut
ExpectErr "${code_unchanged}"
ExpectErr "The checksum table: 1 version(s) added: 99.0.0"
ExpectErr "The checksum table: 1 version(s) removed: ${first}"
ExpectNoErr "WARN"

TestCase "a changed checksum"
Reset
first=$(FirstVersion)
Variant 'heredoc && $1 == "'"${first}"'" { $3 = "'"${sha_a}"'" } { print }'
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectNoOut
ExpectErr "${code_unchanged}"
ExpectErr "The checksum table: the checksums of 1 version(s) changed: ${first}."

TestCase "a change to the code"
Reset
Variant '{ print } $0 == "# versenv common" { print "# a change to the code" }'
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectOut "+# a change to the code"
ExpectErr "${code_changed}"

TestCase "code after the here-document of the table"
Reset
Variant '{ print } block && $0 == "EOF" { print "echo injected" }'
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectOut "+echo injected"
ExpectErr "${code_changed}"

TestCase "code on the line that opens the here-document"
Reset
Variant "\$0 == \"  cat <<'EOF'\" { print \"  cat <<'EOF'; echo injected\"; next } { print }"
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectOut "+  cat <<'EOF'; echo injected"
ExpectErr "${code_changed}"

TestCase "a row that ends the here-document early"
Reset
first=$(FirstVersion)
Variant '{ print } heredoc && $1 == "'"${first}"'" { print "EOF"; print "echo injected"; print "cat <<'"'EOF'"'" }'
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectOut "+echo injected"
ExpectErr "${code_changed}"

TestCase "a script without a table"
Reset
Variant '/^# BEGIN versenv checksums/ { skip = 1 } !skip { print } /^# END versenv checksums$/ { skip = 0 }'
cp "${work:?}/new" "${work:?}/repo/${tool:?}"
cp "${work:?}/before" "${work:?}/new"
Serve "${work:?}/new"
SelfUpdate
ExpectUpdated
ExpectErr "${code_changed}"
ExpectErr "version(s) added: "

TestCase "a failed download"
Reset
SelfUpdate
ExpectRefused "failed to download https://${url_dir}/${tool}"

TestCase "an error page"
Reset
echo "<html>Not Found</html>" >"${work:?}/new"
Serve "${work:?}/new"
SelfUpdate
ExpectRefused "https://${url_dir}/${tool} is not a versenv script of ${tool}"

TestCase "the script of another program"
Reset
Serve "${repo_root:?}/bin/packer"
SelfUpdate
ExpectRefused "https://${url_dir}/${tool} is not a versenv script of ${tool}"

TestCase "two tables"
Reset
Variant '{ print } /^# END versenv checksums$/ { print "# BEGIN versenv checksums"; print "# END versenv checksums" }'
Serve "${work:?}/new"
SelfUpdate
ExpectRefused "https://${url_dir}/${tool} is not a versenv script of ${tool}"

TestCase "a row whose published time is not a number"
Reset
first=$(FirstVersion)
Variant 'heredoc && $1 == "'"${first}"'" { $2 = "PATH[$(echo${IFS}injected)]" } { print }'
Serve "${work:?}/new"
SelfUpdate
ExpectRefused "https://${url_dir}/${tool} is not a versenv script of ${tool}: its checksum table has a row that is not"

TestCase "a row with a field that is not a sha256"
Reset
first=$(FirstVersion)
Variant 'heredoc && $1 == "'"${first}"'" { $0 = $0 " *" } { print }'
Serve "${work:?}/new"
SelfUpdate
ExpectRefused "https://${url_dir}/${tool} is not a versenv script of ${tool}: its checksum table has a row that is not"

# install.sh

TestCase "install.sh"
Reset
Serve "${repo_root:?}/bin/terraform" terraform
Serve "${repo_root:?}/bin/packer" packer
Run "${work:?}/repo" VERSENV_PATH="${work:?}/installed" VERSENV_SCRIPTS=terraform,packer -- "${test_bash:?}" "${repo_root:?}/install.sh"
if [[ "${status}" -ne 0 ]]; then
  Fail "exit status ${status}, expected 0"
fi
for name in terraform packer; do
  cmp -s "${repo_root:?}/bin/${name}" "${work:?}/installed/${name}" || Fail "did not install ${name}"
  IsExecutable "${work:?}/installed/${name}" || Fail "the mode of ${name} is not 755"
done
[[ "$(Names "${work:?}/installed")" = "packer terraform " ]] || Fail "files left: $(Names "${work:?}/installed")"

TestCase "install.sh from the standard input"
Reset
Serve "${repo_root:?}/bin/terraform" terraform
stdin="${repo_root:?}/install.sh" Run "${work:?}/repo" VERSENV_PATH="${work:?}/installed" VERSENV_SCRIPTS=terraform -- "${test_bash:?}" -s
if [[ "${status}" -ne 0 ]]; then
  Fail "exit status ${status}, expected 0"
fi
cmp -s "${repo_root:?}/bin/terraform" "${work:?}/installed/terraform" || Fail "did not install terraform"

TestCase "install.sh keeps the script when the download fails"
Reset
mkdir -p "${work:?}/installed"
echo "old" >"${work:?}/installed/terraform"
Run "${work:?}/repo" VERSENV_PATH="${work:?}/installed" VERSENV_SCRIPTS=terraform -- "${test_bash:?}" "${repo_root:?}/install.sh"
if [[ "${status}" -eq 0 ]]; then
  Fail "succeeded, expected a failure"
fi
[[ "$(cat "${work:?}/installed/terraform")" = old ]] || Fail "the script changed"
[[ "$(Names "${work:?}/installed")" = "terraform " ]] || Fail "files left: $(Names "${work:?}/installed")"

TestCase "install.sh keeps the script when the download breaks off"
Reset
mkdir -p "${work:?}/installed"
echo "old" >"${work:?}/installed/terraform"
head -c 1000 "${repo_root:?}/bin/terraform" >"${work:?}/new"
Serve "${work:?}/new" terraform.partial
Run "${work:?}/repo" VERSENV_PATH="${work:?}/installed" VERSENV_SCRIPTS=terraform -- "${test_bash:?}" "${repo_root:?}/install.sh"
if [[ "${status}" -eq 0 ]]; then
  Fail "succeeded, expected a failure"
fi
[[ "$(cat "${work:?}/installed/terraform")" = old ]] || Fail "the script changed"
[[ "$(Names "${work:?}/installed")" = "terraform " ]] || Fail "files left: $(Names "${work:?}/installed")"

TestCase "self-update keeps the script when the download breaks off"
Reset
head -c 1000 "${work:?}/before" >"${work:?}/new"
Serve "${work:?}/new" "${tool:?}.partial"
SelfUpdate
ExpectRefused "failed to download https://${url_dir}/${tool}"

# Every script must accept itself: a script whose exe_filename line or here-document differs from what the
# common section expects would refuse every update, or report its whole table as code.
for script in "${repo_root:?}"/bin/*; do
  tool=$(basename "${script:?}")
  TestCase "${tool} updates to itself"
  Reset
  [[ -n "$(FirstVersion)" ]] || Fail "found no row in the checksum table"
  cp "${work:?}/before" "${work:?}/new"
  Serve "${work:?}/new"
  SelfUpdate
  ExpectUpdated
  ExpectErr "The code of ./${tool} is unchanged."
  ExpectErr "The checksum table is unchanged."
done

if [[ "${failures}" -gt 0 ]]; then
  echo "${failures} failure(s)" >&2
  exit 1
fi
echo "PASS: tests/self_update_test.sh" >&2
