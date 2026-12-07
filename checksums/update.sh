#!/usr/bin/env bash
# checksums/update.sh maintains checksums/<tool>.tsv and the checksum table embedded in bin/<tool>.
#
# Usage:
#   checksums/update.sh [<tool>...]
#       Record the stable versions that upstream has published at least CHECKSUMS_ADMIT_DAYS days ago,
#       check every recorded row against upstream again, and regenerate the embedded tables.
#       Without tools, it updates every tool that has a provider.
#   checksums/update.sh --check [<tool>...]
#       Check offline that each tsv is well-formed and that each embedded table matches its tsv.
#       Without tools, it checks every checksums/*.tsv.
#
# Environment variables:
#   CHECKSUMS_ADMIT_DAYS    Days that must pass after publication before a version is recorded (default: 7).
#   CHECKSUMS_SUMMARY_FILE  When set, a Markdown list item for each recorded version is appended to this file.
#
# A tsv row is "<version>\t<published epoch>\t<published at>\t<sha256>[\t<sha256>...]", sorted by version.
# The published time is the Last-Modified time of the pinned artifact when the row was first recorded.
# A row is written once. A later run fails when upstream no longer matches one of its sha256 digests,
# so that a maintainer looks into it; this script never rewrites a recorded row.
set -Eeuo pipefail

# The number of the latest versions that bin/<tool> embeds.
embed_count=100
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)

# HashiCorp releases: the table pins <tool>_<version>_SHA256SUMS, which HashiCorp signs with this key.
# checksums/keys/hashicorp.asc is a copy of https://www.hashicorp.com/.well-known/pgp-key.txt.
hashicorp_url=https://releases.hashicorp.com
hashicorp_key_file="${repo_root:?}/checksums/keys/hashicorp.asc"
hashicorp_fingerprint=C874011F0AB405110D02105534365D9472D7468F

Log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*" >&2; }
Die() {
  Log "ERROR: $*"
  exit 1
}

Sha256() {
  if command -v sha256sum >/dev/null; then
    sha256sum "${1:?}" | awk '{print $1}'
  else
    shasum -a 256 "${1:?}" | awk '{print $1}'
  fi
}

# ParseHTTPDate <IMF-fixdate> prints Unix seconds.
ParseHTTPDate() {
  date -u -d "${1:?}" +%s 2>/dev/null || LC_ALL=C date -u -j -f '%a, %d %b %Y %H:%M:%S GMT' "${1:?}" +%s 2>/dev/null || Die "cannot parse the date: ${1:?}"
}

FormatEpoch() {
  date -u -d "@${1:?}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "${1:?}" +%Y-%m-%dT%H:%M:%SZ
}

Fetch() { curl --tlsv1.2 --connect-timeout 10 --retry 3 -fsSL "${1:?}" -o "${2:?}" || Die "failed to download ${1:?}"; }

# A function called in a command substitution runs without "set -e", so these check each status explicitly.

# LastModified <url> prints the Last-Modified time of the URL in Unix seconds.
LastModified() {
  local headers last_modified
  headers=$(curl --tlsv1.2 --connect-timeout 10 --retry 3 -fsSIL "${1:?}" | tr -d '\r') || Die "failed to get the headers of ${1:?}"
  last_modified=$(echo "${headers}" | awk -F': ' 'tolower($1) == "last-modified" { v = $2 } END { print v }')
  [[ -n "${last_modified}" ]] || Die "no Last-Modified header: ${1:?}"
  ParseHTTPDate "${last_modified}"
}

ProviderOf() {
  case "${1:?}" in
  terraform | packer) echo Hashicorp ;;
  *) return 1 ;;
  esac
}

HashicorpIndexURL() { echo "${hashicorp_url:?}/${1:?}/"; }
HashicorpPinnedURL() { echo "${hashicorp_url:?}/${1:?}/${2:?}/${1:?}_${2:?}_SHA256SUMS"; }
HashicorpReleaseURL() { echo "https://github.com/hashicorp/${1:?}/releases/tag/v${2:?}"; }

HashicorpVersions() {
  local index
  index=$(curl --tlsv1.2 --connect-timeout 10 --retry 3 -fsSL "$(HashicorpIndexURL "${1:?}")") || Die "failed to download the index of ${1:?}"
  echo "${index}" | { grep -Eo "/${1:?}/[^/\"]+" || true; } | sed "s@^/${1:?}/@@" | awk '/^[0-9]+\.[0-9]+\.[0-9]+$/' | sort -uV
}

# HashicorpFetch <tool> <version> <path> downloads the pinned artifact to <path> and verifies its signature.
HashicorpFetch() {
  local url status
  url=$(HashicorpPinnedURL "${1:?}" "${2:?}")
  Fetch "${url:?}" "${3:?}"
  Fetch "${url:?}.72D7468F.sig" "${3:?}.sig"
  # gpgv checks a signature against the given keyring only, without a trust database or gpg-agent.
  if [[ ! -f "${work_dir:?}/gnupg/hashicorp.gpg" ]]; then
    mkdir -m 700 "${work_dir:?}/gnupg"
    gpg --homedir "${work_dir:?}/gnupg" --batch --dearmor <"${hashicorp_key_file:?}" >"${work_dir:?}/gnupg/hashicorp.gpg"
  fi
  status=$(gpgv --homedir "${work_dir:?}/gnupg" --keyring "${work_dir:?}/gnupg/hashicorp.gpg" --status-fd 1 "${3:?}.sig" "${3:?}" 2>/dev/null) || Die "bad signature: ${url:?}"
  grep -Eq "^\[GNUPG:\] VALIDSIG .* ${hashicorp_fingerprint:?}\$" <<<"${status}" || Die "not signed by ${hashicorp_fingerprint:?}: ${url:?}"
}

# ValidateTSV <tsv> fails unless every row is well-formed and the versions are unique.
ValidateTSV() {
  awk -F'\t' '
    /^#/ { next }
    NF < 4 || $1 !~ /^[0-9A-Za-z][0-9A-Za-z._+-]*$/ || $2 !~ /^[0-9]+$/ { bad = NR; exit }
    { for (i = 4; i <= NF; i++) if ($i !~ /^[0-9a-f]+$/ || length($i) != 64) { bad = NR; exit } }
    seen[$1]++ { bad = NR; exit }
    END { if (bad) { print FILENAME ":" bad ": malformed or duplicate row" > "/dev/stderr"; exit 1 } }
  ' "${1:?}"
}

# TableBlock <tool> prints the block that bin/<tool> embeds between the BEGIN and END lines.
TableBlock() {
  local tsv="${repo_root:?}/checksums/${1:?}.tsv"
  echo "# BEGIN versenv checksums: generated by checksums/update.sh from checksums/${1:?}.tsv. Do not edit."
  echo "ProgramChecksums() {"
  echo "  cat <<'EOF'"
  awk -F'\t' '!/^#/' "${tsv:?}" | tail -n "${embed_count:?}" | awk -F'\t' '{ line = $1 " " $2; for (i = 4; i <= NF; i++) line = line " " $i; print line }'
  echo "EOF"
  echo "}"
  echo "# END versenv checksums"
}

# EmbeddedBlock <tool> prints the block that bin/<tool> embeds, and fails unless it has exactly one.
EmbeddedBlock() {
  local script="${repo_root:?}/bin/${1:?}"
  awk '
    /^# BEGIN versenv checksums/ { begin++; inside = 1 }
    inside { print }
    /^# END versenv checksums/ { end++; inside = 0 }
    END { if (begin != 1 || end != 1 || inside) exit 1 }
  ' "${script:?}" || Die "${script:?} must have exactly one checksum block"
}

Embed() {
  local script="${repo_root:?}/bin/${1:?}" block="${work_dir:?}/${1:?}.block" updated="${work_dir:?}/${1:?}.script"
  EmbeddedBlock "${1:?}" >/dev/null
  TableBlock "${1:?}" >"${block:?}"
  awk -v block="${block:?}" '
    /^# BEGIN versenv checksums/ { while ((getline line < block) > 0) print line; skip = 1; next }
    /^# END versenv checksums/ { skip = 0; next }
    !skip { print }
  ' "${script:?}" >"${updated:?}"
  # cat keeps the mode of the script.
  cat "${updated:?}" >"${script:?}"
}

UpdateTool() {
  local tool="${1:?}" provider tsv rows versions version row published now admit_seconds pinned sum
  provider=$(ProviderOf "${tool:?}") || Die "no provider for ${tool:?}"
  tsv="${repo_root:?}/checksums/${tool:?}.tsv"
  rows="${work_dir:?}/${tool:?}.rows"
  if [[ ! -f "${tsv:?}" ]]; then
    printf '# version\tpublished_epoch\tpublished_at\tsha256...\n' >"${tsv:?}"
  fi
  ValidateTSV "${tsv:?}" || Die "invalid ${tsv:?}"
  awk '!/^#/' "${tsv:?}" >"${rows:?}"
  admit_seconds=$((10#${CHECKSUMS_ADMIT_DAYS:-7} * 86400))
  now=$(date +%s)

  # Check every recorded row against upstream again.
  while IFS= read -r row; do
    version=$(echo "${row}" | cut -f1)
    pinned="${work_dir:?}/${tool:?}_${version:?}"
    "${provider:?}Fetch" "${tool:?}" "${version:?}" "${pinned:?}"
    sum=$(Sha256 "${pinned:?}")
    # awk reads to the end so that the writer never gets SIGPIPE under pipefail.
    awk -F'\t' -v s="${sum:?}" '{ for (i = 4; i <= NF; i++) if ($i == s) found = 1 } END { exit !found }' <<<"${row}" ||
      Die "${tool:?} ${version:?}: upstream $("${provider:?}PinnedURL" "${tool:?}" "${version:?}") has sha256 ${sum:?}, which checksums/${tool:?}.tsv does not list"
  done <"${rows:?}"

  # Record new versions.
  versions=$("${provider:?}Versions" "${tool:?}")
  [[ -n "${versions}" ]] || Die "no stable version of ${tool:?} upstream"
  for version in ${versions}; do
    if awk -F'\t' -v v="${version:?}" '$1 == v { found = 1 } END { exit !found }' "${rows:?}"; then
      continue
    fi
    published=$(LastModified "$("${provider:?}PinnedURL" "${tool:?}" "${version:?}")")
    if ((now - published < admit_seconds)); then
      Log "skip ${tool:?} ${version:?}: published at $(FormatEpoch "${published:?}"), less than ${CHECKSUMS_ADMIT_DAYS:-7} days ago"
      continue
    fi
    pinned="${work_dir:?}/${tool:?}_${version:?}"
    "${provider:?}Fetch" "${tool:?}" "${version:?}" "${pinned:?}"
    sum=$(Sha256 "${pinned:?}")
    printf '%s\t%s\t%s\t%s\n' "${version:?}" "${published:?}" "$(FormatEpoch "${published:?}")" "${sum:?}" >>"${rows:?}"
    Log "record ${tool:?} ${version:?}: published at $(FormatEpoch "${published:?}"), sha256 ${sum:?}"
    if [[ -n "${CHECKSUMS_SUMMARY_FILE:-}" ]]; then
      echo "- ${tool:?} ${version:?} (published at $(FormatEpoch "${published:?}")): $("${provider:?}ReleaseURL" "${tool:?}" "${version:?}")" >>"${CHECKSUMS_SUMMARY_FILE:?}"
    fi
  done

  { awk '/^#/' "${tsv:?}" && sort -t "$(printf '\t')" -k1,1V "${rows:?}"; } >"${work_dir:?}/${tool:?}.tsv"
  ValidateTSV "${work_dir:?}/${tool:?}.tsv" || Die "generated an invalid tsv for ${tool:?}"
  cat "${work_dir:?}/${tool:?}.tsv" >"${tsv:?}"
  Embed "${tool:?}"
}

CheckTool() {
  local tool="${1:?}" tsv="${repo_root:?}/checksums/${1:?}.tsv"
  [[ -f "${tsv:?}" ]] || Die "not found: checksums/${tool:?}.tsv"
  ValidateTSV "${tsv:?}" || Die "invalid checksums/${tool:?}.tsv"
  if [[ "$(EmbeddedBlock "${tool:?}")" != "$(TableBlock "${tool:?}")" ]]; then
    Die "the table in bin/${tool:?} does not match checksums/${tool:?}.tsv. Run checksums/update.sh ${tool:?}"
  fi
  Log "ok ${tool:?}"
}

CleanupWorkDir() { rm -rf "${work_dir:?}"; }

Main() {
  local mode=update tool tools=()
  if [[ "${1:-}" = --check ]]; then
    mode=check
    shift
  fi
  local days_re='^[0-9]{1,5}$'
  [[ "${CHECKSUMS_ADMIT_DAYS:-7}" =~ ${days_re} ]] || Die "CHECKSUMS_ADMIT_DAYS must be an integer from 0 to 99999"
  tools=("$@")
  if [[ ${#tools[@]} -eq 0 ]]; then
    if [[ "${mode}" = check ]]; then
      for tool in "${repo_root:?}"/checksums/*.tsv; do
        [[ -f "${tool}" ]] && tools+=("$(basename "${tool}" .tsv)")
      done
    else
      tools=(packer terraform)
    fi
  fi
  work_dir=$(mktemp -d "${TMPDIR:-/tmp}/versenv-checksums.XXXXXX")
  trap CleanupWorkDir EXIT
  for tool in "${tools[@]}"; do
    if [[ "${mode}" = check ]]; then
      CheckTool "${tool}"
    else
      UpdateTool "${tool}"
    fi
  done
}

# Run only when executed, so that tests can source this script.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  Main "$@"
fi
