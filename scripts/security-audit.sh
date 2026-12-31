#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

FOUND=0

scan_pattern() {
    local label="$1"
    local regex="$2"

    local matches
    matches=$(grep -RInE \
        --exclude-dir=.build \
        --exclude-dir=.git \
        --exclude-dir=.swiftpm \
        --exclude-dir=HIDBug.app \
        --exclude=security-audit.sh \
        --exclude=security_audit.py \
        -- "${regex}" . 2>/dev/null || true)

    if [[ -n "${matches}" ]]; then
        echo "FAIL [${label}]:"
        echo "${matches}"
        FOUND=1
    fi
}

# Build sensitive prefixes dynamically so this script never triggers itself
GOOGLE_API_RE="AIza""Sy[A-Za-z0-9_-]{33}"
GOOGLE_SECRET_RE="GOC""SPX-[A-Za-z0-9_-]{20,}"
GOOGLE_TOKEN_RE="ya""29\.[A-Za-z0-9._-]{20,}"
PRIVATE_ICS_RE="calendar\.google\.com/calendar/ical/[^/\"'[:space:]]+/private-[A-Za-z0-9_-]+/basic\.ics"
OPENAI_KEY_RE="sk""-[A-Za-z0-9_-]{48}"
GITHUB_PAT_RE="gh""p_[A-Za-z0-9]{36}"
PEM_KEY_RE="-----BEGIN (RSA |EC |OPENSSH )?PRIV""ATE KEY-----"
PUBLIC_ENV_RE="NEXT_PUBLIC_[A-Z0-9_]*(SECRET|KEY|TOKEN)"

scan_pattern "Google / Gemini API Key" "${GOOGLE_API_RE}"
scan_pattern "Google OAuth Client Secret" "${GOOGLE_SECRET_RE}"
scan_pattern "Google OAuth Access Token" "${GOOGLE_TOKEN_RE}"
scan_pattern "Private Google Calendar ICS URL" "${PRIVATE_ICS_RE}"
scan_pattern "OpenAI API Key" "${OPENAI_KEY_RE}"
scan_pattern "GitHub Personal Access Token" "${GITHUB_PAT_RE}"
scan_pattern "PEM Private Key" "${PEM_KEY_RE}"
scan_pattern "Public Client Secret Exposure" "${PUBLIC_ENV_RE}"

if [[ "${FOUND}" -ne 0 ]]; then
    echo "Security audit FAILED: potential secrets detected." >&2
    exit 1
fi

echo "Security audit PASSED: zero leaks detected."
