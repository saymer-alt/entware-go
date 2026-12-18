#!/bin/sh
set -eu

REPO="saymer-alt/entware-go"
RELEASE_TAG="latest"
STATE_DIR="/opt/etc/warpscout"
BIN="/opt/bin/warpscout"
ACCOUNT_FILE="${STATE_DIR}/warpscout-account.json"

say() {
    printf '%s\n' "$*"
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

cleanup_dir=""
cleanup() {
    if [ -n "${cleanup_dir}" ] && [ -d "${cleanup_dir}" ]; then
        rm -rf -- "${cleanup_dir}"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

command -v opkg >/dev/null 2>&1 || die "opkg not found; Entware is required"
command -v curl >/dev/null 2>&1 || die "curl not found; install it first: opkg update && opkg install curl libcurl ca-bundle"

arch="$(uname -m 2>/dev/null || true)"
[ "${arch}" = "aarch64" ] || die "unsupported CPU architecture: ${arch:-unknown}; WARPSCOUT package is aarch64-only"

if ! opkg print-architecture 2>/dev/null | grep -Eq '^arch aarch64-3\.10(_kn)?[[:space:]]'; then
    die "Entware aarch64-3.10 architecture was not found"
fi

[ -d /opt ] || die "/opt is not available"
mkdir -p "${STATE_DIR}"
chmod 700 "${STATE_DIR}"

say "==> Installing WARPSCOUT for ARM64 Entware"

if opkg update && opkg install warpscout; then
    say "==> Installed/updated WARPSCOUT from Entware feed"
    say "==> Note: a successful feed install does not prove it is the newest build; the feed can lag the GitHub latest release. Run the warpscout/update.sh updater to check and update with SHA-256 verification."
else
    say "==> WARPSCOUT is not available from the configured feed yet; falling back to GitHub latest release"

    api="https://api.github.com/repos/${REPO}/releases/tags/${RELEASE_TAG}"
    prefix="https://github.com/${REPO}/releases/download/${RELEASE_TAG}/"
    validate_asset_source() {
        # Shared by the jq and no-jq paths: the asset must carry the strict
        # canonical name, resolve exactly to the official release location,
        # and, when the parsed release supplies it, a well-formed SHA-256
        # digest. _vas_name may be empty (no-jq path): the URL basename is
        # used instead; a parsed JSON name is cross-checked against the URL.
        _vas_url="$1"
        _vas_json_name="${2:-}"
        _vas_digest="${3:-}"
        _vas_name="$(basename "${_vas_url}")"
        if [ -n "${_vas_json_name}" ] && [ "${_vas_json_name}" != "${_vas_name}" ]; then
            die "unexpected WARPSCOUT asset download URL"
        fi
        printf '%s\n' "${_vas_name}" |
            grep -Eq '^warpscout_[0-9]+\.[0-9]+\.[0-9]+-[0-9]+_aarch64-3\.10\.ipk$' ||
            die "unexpected WARPSCOUT asset name"
        [ "${_vas_url}" = "${prefix}${_vas_name}" ] ||
            die "unexpected WARPSCOUT asset download URL"
        if [ -n "${_vas_digest}" ]; then
            printf '%s\n' "${_vas_digest}" | grep -Eq '^sha256:[0-9a-f]{64}$' ||
                die "missing or invalid GitHub SHA-256 digest"
        fi
    }

    cleanup_dir="$(umask 077; mktemp -d "${TMPDIR:-/tmp}/warpscout-install.XXXXXX")" ||
        die "could not create private download directory"
    chmod 700 "${cleanup_dir}" || die "could not secure download directory"

    release_json="${cleanup_dir}/release.json"
    curl -fSsL --retry 3 --connect-timeout 15 -o "${release_json}" "${api}" ||
        die "could not read GitHub release metadata from ${RELEASE_TAG} (HTTP error or timeout)"

    asset_name=""
    asset_digest=""
    asset_url=""
    if command -v jq >/dev/null 2>&1; then
        # Entware jq is built without Oniguruma: do not use test()/match().
        # Select candidates by prefix/suffix only; strict name, URL and
        # SHA-256 validation is performed by validate_asset_source below.
        jq -er '
            [ .assets[]
              | select(.name | type == "string")
              | select(.name | startswith("warpscout_"))
              | select(.name | endswith("_aarch64-3.10.ipk"))
            ] as $items
            | if ($items | length) != 1 then
                  error("expected exactly one ARM64 WARPSCOUT IPK")
              else
                  $items[0]
              end
            | .name, .digest, .browser_download_url
        ' "${release_json}" > "${cleanup_dir}/asset.fields" ||
            die "missing, ambiguous, or malformed WARPSCOUT GitHub release asset"
        asset_name="$(sed -n '1p' "${cleanup_dir}/asset.fields")"
        asset_digest="$(sed -n '2p' "${cleanup_dir}/asset.fields")"
        asset_url="$(sed -n '3p' "${cleanup_dir}/asset.fields")"
        if [ "${asset_digest}" = "null" ]; then
            asset_digest=""
        fi
        validate_asset_source "${asset_url}" "${asset_name}" "${asset_digest}"
    else
        asset_url="$(grep -o 'https://[^"]*warpscout_[^"]*_aarch64-3\.10\.ipk' "${release_json}" | head -n 1 || true)"
        # Without jq the release is not parsed structurally, so apply the
        # same shared source validation as the jq path.
        if [ -n "${asset_url}" ]; then
            validate_asset_source "${asset_url}"
        fi
        say "==> WARNING: jq is not available; the GitHub asset SHA-256 cannot be verified on this download"
    fi

    [ -n "${asset_url}" ] || die "could not resolve the latest WARPSCOUT aarch64 IPK from GitHub release ${RELEASE_TAG}"

    cleanup_file="${cleanup_dir}/$(basename "${asset_url}")"
    say "==> Downloading $(basename "${cleanup_file}")"
    curl -fSL --retry 3 --connect-timeout 15 -o "${cleanup_file}" "${asset_url}"

    if [ -n "${asset_digest}" ]; then
        command -v sha256sum >/dev/null 2>&1 ||
            die "sha256sum is required to verify the GitHub asset digest; nothing was installed"
        actual_digest="$(sha256sum "${cleanup_file}" | awk '{ print $1 }')"
        [ "${actual_digest}" = "${asset_digest#sha256:}" ] ||
            die "WARPSCOUT IPK SHA-256 mismatch; nothing was installed"
        say "==> SHA-256 verified: ${actual_digest}"
    elif command -v jq >/dev/null 2>&1; then
        say "==> WARNING: GitHub release asset has no SHA-256 digest metadata; installing without checksum verification"
    fi

    say "==> Installing ${cleanup_file}"
    opkg install "${cleanup_file}"
fi

[ -x "${BIN}" ] || die "WARPSCOUT binary was not installed at ${BIN}"

version="$("${BIN}" version 2>/dev/null || true)"
[ -n "${version}" ] || die "WARPSCOUT was installed but version check failed"
say "==> WARPSCOUT ${version} is ready"

if [ -s "${ACCOUNT_FILE}" ]; then
    chmod 600 "${ACCOUNT_FILE}" 2>/dev/null || true
    say "==> Existing WARP account found; registration skipped"
else
    say "==> Registering a fresh WARP account"
    if (
        umask 077
        cd "${STATE_DIR}"
        "${BIN}" register
    ); then
        [ -f "${ACCOUNT_FILE}" ] && chmod 600 "${ACCOUNT_FILE}" 2>/dev/null || true
        say "==> WARP account registered"
    else
        die "WARPSCOUT is installed, but WARP account registration failed; retry with: cd ${STATE_DIR} && warpscout register"
    fi
fi

say ""
say "WARPSCOUT installation complete."
say "State directory: ${STATE_DIR}"
say "Account file: ${ACCOUNT_FILE} (keep it private)"
say ""
say "Recommended filtered-network workflow:"
say "  cd ${STATE_DIR}"
say "  JT=4   # safe starting point for the 512 MB target"
say "  warpscout scan -p awg -P -jt \"\$JT\" -gen-i1 quic"
say "  warpscout scan -p awg -P -jt \"\$JT\" -gen-i1 quic -exclude-country RU"
say "  warpscout find-junk -jt \"\$JT\" -gen-i1 random   # only if I1 profiles fail"
say "  warpscout find-sni -p masque-h2 -jt \"\$JT\""
say "  warpscout find-sni -p masque -jt \"\$JT\""
say ""
say "Use the SNI printed by find-sni for the matching H2/H3 scan."
say "MASQUE node/country filters are intentionally unsupported: its NODE is path-selected."
say "Plain WG is useful only as a baseline on filtering networks."
say "On a tested KN-1812 with 1 GB RAM, -jt 16 ran comfortably."
