#!/usr/bin/env bash
# checksums/update.sh maintains checksums/<tool>.tsv and the checksum table embedded in bin/<tool>.
#
# Usage:
#   checksums/update.sh [<tool>...]
#       Record the stable versions that upstream has published at least CHECKSUMS_ADMIT_DAYS days ago,
#       check the recorded rows against upstream again, and regenerate the embedded tables.
#       Without tools, it updates every tool that has a checksums/<tool>.tsv. Name a tool to create its tsv.
#   checksums/update.sh --check [<tool>...]
#       Check offline that each tsv is well-formed and that each embedded table matches its tsv.
#       Without tools, it checks every checksums/*.tsv.
#
# Environment variables:
#   CHECKSUMS_ADMIT_DAYS    Days that must pass after publication before a version is recorded (default: 7).
#   CHECKSUMS_SUMMARY_FILE  When set, a Markdown list item for each recorded version is appended to this file.
#
# Exit status: 0 on success; 3 when every tool was updated, but a version newer than the newest recorded
# version of a tool has no artifact upstream, which happens when upstream renames its artifacts; 1 on an error.
#
# A tsv row is "<version>\t<published epoch>\t<published at>\t<sha256>[\t<sha256>...]", sorted by version.
# The published time is the latest Last-Modified time of the pinned artifacts when the row was first recorded,
# or of the file that ScriptPublishedURL names instead.
# A row is written once. A later run fails when upstream has a sha256 digest that the row does not list,
# so that a maintainer looks into it; this script never rewrites a recorded row.
#
# A run considers the upstream versions newer than the oldest recorded version, or every upstream version
# when the tsv has no row. A version is skipped when upstream has no artifact for it.
#
# Providers:
#   Hashicorp  terraform and packer. The table pins <tool>_<version>_SHA256SUMS, whose signature this script
#              verifies with checksums/keys/hashicorp.asc.
#   Script     every other tool. It calls the functions of bin/<tool> as if it ran on each of "platforms":
#              - When bin/<tool> defines ProgramChecksumFileURL, the table pins that checksum file, which must
#                list the artifact of at least one platform as bin/<tool> names it.
#              - Otherwise the table pins the artifact of each platform. The sha256 comes from the checksum
#                file that upstream publishes next to each artifact (ScriptSidecarSuffix), or else from
#                downloading the artifact. A tool whose artifacts are downloaded records only the latest
#                embed_count versions when its tsv has no row, and its recorded rows are not checked again,
#                because that would download every artifact on every run.
set -Eeuo pipefail

# The number of the latest versions that bin/<tool> embeds.
embed_count=100
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)

# HashiCorp releases: the table pins <tool>_<version>_SHA256SUMS, which HashiCorp signs with this key.
# checksums/keys/hashicorp.asc is a copy of https://www.hashicorp.com/.well-known/pgp-key.txt.
hashicorp_url=https://releases.hashicorp.com
hashicorp_key_file="${repo_root:?}/checksums/keys/hashicorp.asc"
hashicorp_fingerprint=C874011F0AB405110D02105534365D9472D7468F

# The platforms that the Script provider computes the artifacts of, as "<uname -s>/<uname -m>".
platforms="Darwin/x86_64 Darwin/arm64 Linux/x86_64 Linux/aarch64"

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

# Head <url> prints the headers of the final response, and returns 2 when the URL is not found.
Head() {
  local headers status code=0
  headers=$(curl --tlsv1.2 --connect-timeout 10 --retry 3 -sSIL "${1:?}") || code=$?
  # curl reports a missing file:// URL, which the tests use, with exit code 37.
  if [[ "${code}" -eq 37 ]]; then
    return 2
  fi
  [[ "${code}" -eq 0 ]] || Die "failed to get the headers of ${1:?}"
  headers=$(echo "${headers}" | tr -d '\r')
  # A file:// URL has no status line.
  status=$(echo "${headers}" | awk '/^HTTP\// { s = $2 } END { print s }')
  case "${status:-200}" in
  2??) echo "${headers}" ;;
  404) return 2 ;;
  *) Die "HTTP ${status} from ${1:?}" ;;
  esac
}

# LastModified <url> prints the Last-Modified time of the URL in Unix seconds, and returns 2 when the URL is not found.
LastModified() {
  local headers last_modified code=0
  headers=$(Head "${1:?}") || code=$?
  if [[ "${code}" -ne 0 ]]; then
    return "${code}"
  fi
  last_modified=$(echo "${headers}" | awk -F': ' 'tolower($1) == "last-modified" { v = $2 } END { print v }')
  [[ -n "${last_modified}" ]] || Die "no Last-Modified header: ${1:?}"
  ParseHTTPDate "${last_modified}"
}

# LatestModified <url>... prints the latest Last-Modified time of the URLs that exist, or nothing when none exists.
LatestModified() {
  local url modified latest="" code
  for url in "$@"; do
    code=0
    modified=$(LastModified "${url:?}") || code=$?
    if [[ "${code}" -eq 2 ]]; then
      continue
    elif [[ "${code}" -ne 0 ]]; then
      exit 1
    fi
    if [[ -z "${latest}" ]] || ((modified > latest)); then
      latest="${modified}"
    fi
  done
  echo "${latest}"
}

# FetchIfFound <url> <path> downloads the URL to the path, and returns 2 when the URL is not found.
FetchIfFound() {
  local status code=0
  status=$(curl --tlsv1.2 --connect-timeout 10 --retry 3 -sSL -o "${2:?}" -w '%{http_code}' "${1:?}") || code=$?
  if [[ "${code}" -eq 37 ]]; then
    return 2
  fi
  [[ "${code}" -eq 0 ]] || Die "failed to download ${1:?}"
  # A file:// URL reports 000.
  case "${status}" in
  2?? | 000) ;;
  404) return 2 ;;
  *) Die "HTTP ${status} from ${1:?}" ;;
  esac
}

# A provider defines these functions, which take <tool> [<version>]:
#   <P>Versions     Print the stable versions upstream in ascending order.
#   <P>Published    Print the published time of the version in Unix seconds, or nothing when upstream has no artifact.
#   <P>Sums         Print the sha256 digests of the pinned artifacts, or nothing when upstream has no artifact.
#   <P>Rechecks     Succeed when the recorded rows are checked against upstream again.
#   <P>Capped       Succeed when a tsv without a row records only the latest embed_count versions.
#   <P>ReleaseURL   Print the URL of the release notes.
ProviderOf() {
  case "${1:?}" in
  terraform | packer) echo Hashicorp ;;
  *) [[ -f "${repo_root:?}/bin/${1:?}" ]] && echo Script ;;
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

HashicorpPublished() { LatestModified "$(HashicorpPinnedURL "${1:?}" "${2:?}")"; }
HashicorpRechecks() { return 0; }
HashicorpCapped() { return 1; }

# HashicorpSums <tool> <version> downloads the pinned artifact, verifies its signature and prints its sha256.
HashicorpSums() {
  local url path="${work_dir:?}/${1:?}_${2:?}" status
  url=$(HashicorpPinnedURL "${1:?}" "${2:?}")
  Fetch "${url:?}" "${path:?}"
  Fetch "${url:?}.72D7468F.sig" "${path:?}.sig"
  # gpgv checks a signature against the given keyring only, without a trust database or gpg-agent.
  if [[ ! -f "${work_dir:?}/gnupg/hashicorp.gpg" ]]; then
    [[ -d "${work_dir:?}/gnupg" ]] || mkdir -m 700 "${work_dir:?}/gnupg" || Die "failed to create ${work_dir:?}/gnupg"
    gpg --homedir "${work_dir:?}/gnupg" --batch --dearmor <"${hashicorp_key_file:?}" >"${work_dir:?}/gnupg/hashicorp.gpg" || Die "failed to read ${hashicorp_key_file:?}"
  fi
  status=$(gpgv --homedir "${work_dir:?}/gnupg" --keyring "${work_dir:?}/gnupg/hashicorp.gpg" --status-fd 1 "${path:?}.sig" "${path:?}" 2>/dev/null) || Die "bad signature: ${url:?}"
  grep -Eq "^\[GNUPG:\] VALIDSIG .* ${hashicorp_fingerprint:?}\$" <<<"${status}" || Die "not signed by ${hashicorp_fingerprint:?}: ${url:?}"
  Sha256 "${path:?}"
}

# ScriptCall <tool> <uname -s> <uname -m> <command> [<arg>...] runs the command with the functions of bin/<tool>
# in a subshell, where uname reports the given platform.
ScriptCall() {
  local script="${repo_root:?}/bin/${1:?}" platform_os="${2:?}" platform_arch="${3:?}"
  shift 3
  (
    # shellcheck source=/dev/null
    source "${script:?}"
    # shellcheck disable=SC2329 # the functions of bin/<tool> call it
    uname() {
      case "${1:-}" in
      -s) echo "${platform_os:?}" ;;
      -m) echo "${platform_arch:?}" ;;
      *) command uname "$@" ;;
      esac
    }
    "$@"
  )
}

# ScriptSidecarSuffix <tool> prints the suffix of the checksum file that upstream publishes next to each artifact.
ScriptSidecarSuffix() {
  case "${1:?}" in
  helm | kubectl | sccache) echo .sha256 ;;
  esac
}

# ScriptMode <tool> prints how the table pins the tool: checksum-file, sidecar or download.
ScriptMode() {
  if ScriptCall "${1:?}" Linux x86_64 declare -F ProgramChecksumFileURL >/dev/null; then
    echo checksum-file
  elif [[ -n "$(ScriptSidecarSuffix "${1:?}")" ]]; then
    echo sidecar
  else
    echo download
  fi
}

ScriptVersions() {
  local versions
  versions=$(ScriptCall "${1:?}" Linux x86_64 SubcommandGetProgramVersions) || Die "failed to list the versions of ${1:?}"
  echo "${versions}" | awk '/^[0-9]+\.[0-9]+(\.[0-9]+)?$/' | sort -uV
}

ScriptRechecks() { [[ "$(ScriptMode "${1:?}")" != download ]]; }
ScriptCapped() { [[ "$(ScriptMode "${1:?}")" = download ]]; }

ScriptReleaseURL() {
  local prefix
  # shellcheck disable=SC2016 # the subshell of ScriptCall expands it
  prefix=$(ScriptCall "${1:?}" Linux x86_64 eval 'echo "${git_url_prefix:?}"') || Die "bin/${1:?} has no git_url_prefix"
  case "${1:?}" in
  # aws-cli tags have no "v" prefix.
  aws) echo "${prefix:?}/releases/tag/${2:?}" ;;
  *) echo "${prefix:?}/releases/tag/v${2:?}" ;;
  esac
}

# ScriptArtifactURLs <tool> <version> prints the URL of the artifact for each platform that bin/<tool> supports.
ScriptArtifactURLs() {
  local platform url urls=""
  for platform in ${platforms:?}; do
    # ProgramDownloadURL fails on a platform that the tool does not support.
    url=$(ScriptCall "${1:?}" "${platform%/*}" "${platform#*/}" ProgramDownloadURL "${2:?}" 2>/dev/null) || continue
    urls="${urls}${url}"$'\n'
  done
  [[ -n "${urls}" ]] || Die "bin/${1:?} gives no download URL of ${2:?} for any platform"
  printf '%s' "${urls}" | awk '!seen[$0]++'
}

# ScriptPinnedURLs <tool> <version> prints the URLs that the table pins.
ScriptPinnedURLs() {
  local mode urls url
  mode=$(ScriptMode "${1:?}") || exit 1
  if [[ "${mode:?}" = checksum-file ]]; then
    ScriptCall "${1:?}" Linux x86_64 ProgramChecksumFileURL "${2:?}" || Die "bin/${1:?} gives no checksum file URL"
    return 0
  fi
  urls=$(ScriptArtifactURLs "${1:?}" "${2:?}") || exit 1
  for url in ${urls}; do
    echo "${url}$(ScriptSidecarSuffix "${1:?}")"
  done
}

# ScriptPublishedURL <tool> <version> prints the URL of a file whose Last-Modified time is the published time,
# for a tool whose pinned artifacts have no Last-Modified time.
ScriptPublishedURL() {
  case "${1:?}" in
  # GitHub generates the source archive that bin/aws pins on each request, without Last-Modified.
  # AWS publishes an installer of each version when it releases the version.
  aws) echo "https://awscli.amazonaws.com/awscli-exe-linux-x86_64-${2:?}.zip" ;;
  esac
}

ScriptPublished() {
  local urls
  urls=$(ScriptPublishedURL "${1:?}" "${2:?}")
  if [[ -z "${urls}" ]]; then
    urls=$(ScriptPinnedURLs "${1:?}" "${2:?}") || exit 1
  fi
  # shellcheck disable=SC2086
  LatestModified ${urls}
}

# ListsOnce <checksum file> <filename> succeeds when the file lists the filename exactly once, as bin/* checks it.
ListsOnce() {
  awk -v f="${2:?}" '{ sub(/\r$/, "") } $2 == f || $2 == "*" f { n++ } END { exit n != 1 }' "${1:?}"
}

ScriptSums() {
  local tool="${1:?}" version="${2:?}" mode url urls path="${work_dir:?}/${1:?}_${2:?}" code sum listed=""
  mode=$(ScriptMode "${tool:?}") || exit 1
  urls=$(ScriptPinnedURLs "${tool:?}" "${version:?}") || exit 1
  if [[ "${mode:?}" = checksum-file ]]; then
    code=0
    FetchIfFound "${urls:?}" "${path:?}" || code=$?
    if [[ "${code}" -eq 2 ]]; then
      return 0
    elif [[ "${code}" -ne 0 ]]; then
      exit 1
    fi
    urls=$(ScriptArtifactURLs "${tool:?}" "${version:?}") || exit 1
    for url in ${urls}; do
      if ListsOnce "${path:?}" "$(basename "${url}")"; then
        listed=1
      fi
    done
    if [[ -z "${listed}" ]]; then
      Log "${tool:?} ${version:?}: the checksum file lists no artifact that bin/${tool:?} downloads"
      return 0
    fi
    Sha256 "${path:?}"
    return 0
  fi
  for url in ${urls}; do
    code=0
    FetchIfFound "${url:?}" "${path:?}" || code=$?
    if [[ "${code}" -eq 2 ]]; then
      continue
    elif [[ "${code}" -ne 0 ]]; then
      exit 1
    fi
    if [[ "${mode:?}" = sidecar ]]; then
      # The sha256 is the first field, as in "<sha256>" or "<sha256>  <filename>".
      sum=$(awk 'NR == 1 { print tolower($1) }' "${path:?}")
      [[ "${#sum}" -eq 64 && "${sum}" =~ ^[0-9a-f]+$ ]] || Die "no sha256 in ${url:?}"
    else
      sum=$(Sha256 "${path:?}") || exit 1
    fi
    rm -f "${path:?}"
    echo "${sum:?}"
  done | awk '!seen[$0]++'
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

# VersionsAfter <version> prints the versions from stdin that are newer than the version, in ascending order.
VersionsAfter() {
  { cat && echo "${1:?}"; } | sort -uV | awk -v v="${1:?}" 'found { print } $0 == v { found = 1 }'
}

# NewerVersion <a> <b> succeeds when a is newer than b.
NewerVersion() {
  [[ "${1:?}" != "${2:?}" && "$(printf '%s\n%s\n' "${1:?}" "${2:?}" | sort -V | tail -n 1)" = "${1:?}" ]]
}

# WriteTSV <tool> writes the recorded rows to checksums/<tool>.tsv, sorted by version.
WriteTSV() {
  local tsv="${repo_root:?}/checksums/${1:?}.tsv" rows="${work_dir:?}/${1:?}.rows" sorted="${work_dir:?}/${1:?}.tsv"
  { awk '/^#/' "${tsv:?}" && sort -t "$(printf '\t')" -k1,1V "${rows:?}"; } >"${sorted:?}"
  ValidateTSV "${sorted:?}" || Die "generated an invalid tsv for ${1:?}"
  cat "${sorted:?}" >"${tsv:?}"
}

UpdateTool() {
  local tool="${1:?}" provider tsv rows versions version row published now admit_seconds sums sum oldest newest missing=""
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

  # Check the recorded rows against upstream again.
  if "${provider:?}Rechecks" "${tool:?}"; then
    while IFS= read -r row; do
      version=$(echo "${row}" | cut -f1)
      sums=$("${provider:?}Sums" "${tool:?}" "${version:?}")
      if [[ -z "${sums}" ]]; then
        Log "upstream has no artifact for the recorded ${tool:?} ${version:?}"
      fi
      for sum in ${sums}; do
        # awk reads to the end so that the writer never gets SIGPIPE under pipefail.
        awk -F'\t' -v s="${sum:?}" '{ for (i = 4; i <= NF; i++) if ($i == s) found = 1 } END { exit !found }' <<<"${row}" ||
          Die "${tool:?} ${version:?}: upstream has sha256 ${sum:?}, which checksums/${tool:?}.tsv does not list"
      done
    done <"${rows:?}"
  else
    Log "skip checking the recorded rows of ${tool:?} again: it would download every artifact"
  fi

  # Record new versions.
  versions=$("${provider:?}Versions" "${tool:?}")
  [[ -n "${versions}" ]] || Die "no stable version of ${tool:?} upstream"
  oldest=$(head -n 1 "${rows:?}" | cut -f1)
  if [[ -n "${oldest}" ]]; then
    versions=$(echo "${versions}" | VersionsAfter "${oldest:?}")
  elif "${provider:?}Capped" "${tool:?}"; then
    versions=$(echo "${versions}" | tail -n "${embed_count:?}")
  fi
  for version in ${versions}; do
    if awk -F'\t' -v v="${version:?}" '$1 == v { found = 1 } END { exit !found }' "${rows:?}"; then
      continue
    fi
    published=$("${provider:?}Published" "${tool:?}" "${version:?}")
    if [[ -z "${published}" ]]; then
      Log "skip ${tool:?} ${version:?}: upstream has no artifact for it"
      missing="${missing} ${version:?}"
      continue
    fi
    if ((now - published < admit_seconds)); then
      Log "skip ${tool:?} ${version:?}: published at $(FormatEpoch "${published:?}"), less than ${CHECKSUMS_ADMIT_DAYS:-7} days ago"
      continue
    fi
    sums=$("${provider:?}Sums" "${tool:?}" "${version:?}")
    if [[ -z "${sums}" ]]; then
      Log "skip ${tool:?} ${version:?}: upstream has no artifact for it"
      missing="${missing} ${version:?}"
      continue
    fi
    row="${version:?}"$'\t'"${published:?}"$'\t'"$(FormatEpoch "${published:?}")"
    for sum in ${sums}; do
      row="${row}"$'\t'"${sum:?}"
    done
    echo "${row}" >>"${rows:?}"
    # Write the tsv for each version, so that a failure later keeps what this run has recorded.
    WriteTSV "${tool:?}"
    Log "record ${tool:?} ${version:?}: published at $(FormatEpoch "${published:?}"), sha256 $(echo "${sums}" | paste -sd , -)"
    if [[ -n "${CHECKSUMS_SUMMARY_FILE:-}" ]]; then
      echo "- ${tool:?} ${version:?} (published at $(FormatEpoch "${published:?}")): $("${provider:?}ReleaseURL" "${tool:?}" "${version:?}")" >>"${CHECKSUMS_SUMMARY_FILE:?}"
    fi
  done

  # A version newer than every recorded one without an artifact may mean that upstream renamed its artifacts.
  newest=$(sort -t "$(printf '\t')" -k1,1V "${rows:?}" | tail -n 1 | cut -f1)
  for version in ${missing}; do
    if [[ -z "${newest}" ]] || NewerVersion "${version:?}" "${newest:?}"; then
      Log "ERROR: ${tool:?} ${version:?} is newer than ${newest:-every recorded version}, but upstream has no artifact for it. Check whether bin/${tool:?} still names the artifacts of upstream"
      echo "${tool:?} ${version:?}" >>"${work_dir:?}/missing"
    fi
  done

  WriteTSV "${tool:?}"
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
    for tool in "${repo_root:?}"/checksums/*.tsv; do
      [[ -f "${tool}" ]] && tools+=("$(basename "${tool}" .tsv)")
    done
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
  if [[ -s "${work_dir:?}/missing" ]]; then
    Log "ERROR: upstream has no artifact for these versions, which are newer than every recorded version: $(tr '\n' ',' <"${work_dir:?}/missing" | sed 's/,$//')"
    exit 3
  fi
}

# Run only when executed, so that tests can source this script.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  Main "$@"
fi
