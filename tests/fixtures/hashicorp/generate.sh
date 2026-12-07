#!/usr/bin/env bash
# Generates the signed fixtures of tests/update_test.sh into <dir>.
# It needs gpg with gpg-agent. The keys are for the tests only and have no passphrase.
set -Eeu -o pipefail
out="${1:?usage: generate.sh <dir>}"
mkdir -p "${out:?}"
home=$(mktemp -d "${TMPDIR:-/tmp}/versenv-gpg.XXXXXX")
trap 'gpgconf --homedir "${home:?}" --kill all 2>/dev/null || true; rm -rf "${home:?}"' EXIT
g() { gpg --homedir "${home:?}" --batch --pinentry-mode loopback --passphrase '' "$@"; }
g --quick-gen-key 'versenv test trusted <trusted@example.invalid>' ed25519 sign never
g --quick-gen-key 'versenv test untrusted <untrusted@example.invalid>' ed25519 sign never
fpr() { g --with-colons --list-keys "${1:?}" | awk -F: '$1 == "fpr" { print $10; exit }'; }
trusted=$(fpr trusted@example.invalid)
untrusted=$(fpr untrusted@example.invalid)
g --armor --export "${trusted:?}" "${untrusted:?}" >"${out:?}/keys.asc"
echo "${trusted:?}" >"${out:?}/fingerprint"
sums() { printf '%s  terraform_%s_linux_amd64.zip\n' "$(printf '%s' "${1:?}" | shasum -a 256 | cut -d' ' -f1)" "${2:?}"; }
sign() { g --local-user "${1:?}" --detach-sign --output "${2:?}.sig" "${2:?}"; }
for v in 0.8.0 0.9.0 1.0.0 1.1.0; do sums "zip ${v}" "${v}" >"${out:?}/terraform_${v}_SHA256SUMS"; done
sums "mutated zip 1.0.0" 1.0.0 >"${out:?}/terraform_1.0.0_SHA256SUMS.mutated"
sign "${trusted:?}" "${out:?}/terraform_1.0.0_SHA256SUMS"
sign "${trusted:?}" "${out:?}/terraform_1.0.0_SHA256SUMS.mutated"
sign "${trusted:?}" "${out:?}/terraform_1.1.0_SHA256SUMS"
# 0.9.0 is signed by a key in the keyring other than the trusted one.
sign "${untrusted:?}" "${out:?}/terraform_0.9.0_SHA256SUMS"
# 0.8.0 has the signature of other content.
printf 'other content\n' >"${out:?}/other"
sign "${trusted:?}" "${out:?}/other"
mv "${out:?}/other.sig" "${out:?}/terraform_0.8.0_SHA256SUMS.sig"
rm -f "${out:?}/other"
