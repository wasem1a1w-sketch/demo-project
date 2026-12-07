#!/usr/bin/env bash
#
# Smoke test the local kind deployment.
#
set -euo pipefail

URL="${APP_URL:-http://myproject.127.0.0.1.nip.io:8088}"

fail() {
    printf '\033[1;31mFAIL:\033[0m %s\n' "$*" >&2
    exit 1
}

code="$(curl -s -o /dev/null -w '%{http_code}' "${URL}/up" || true)"
[ "$code" = "200" ] || fail "GET /up returned ${code} (expected 200)"

code="$(curl -s -o /dev/null -w '%{http_code}' "${URL}/" || true)"
case "$code" in
    2* | 3*) ;;
    *) fail "GET / returned ${code}" ;;
esac

printf '\033[1;32mOK:\033[0m %s/up = 200, / = %s\n' "$URL" "$code"
kubectl -n myproject get pods
