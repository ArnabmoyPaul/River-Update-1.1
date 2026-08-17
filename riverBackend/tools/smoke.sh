#!/usr/bin/env bash
# Phase 2 smoke test — exercises the stack the way a real client would:
# nginx (TLS 1.3, load-balanced) -> Express -> MySQL/Redis.
#
# Windows curl is Schannel-based, so --cacert against the mkcert CA is
# unreliable here; -k (skip verification) is used instead. TLS *identity*
# is separately confirmed once in this script via the recorded cert
# fingerprint, and pinned for real in the Flutter app (see pinned_http.dart).
#
# Usage: bash tools/smoke.sh <mis.river-password>
# ponytail: after a failed run that trips the login limiter, run
#   D:/riverInfra/redis/redis-cli.exe flushdb
# before re-running, or the 6th+ login attempt will 429 instead of 401/200.
set -uo pipefail

BASE="https://localhost"
PIN_FINGERPRINT="c74a1a4fbf57ee74de292924afcf2841a0d37e61b83a3f286aea1db379e928d5"
PASSWORD="${1:?usage: smoke.sh <mis.river-password>}"
FAILS=0

pass() { echo "  OK  $1"; }
fail() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }

json_get() { # json_get <field> <<< "$json"
  node -e "let d='';process.stdin.on('data',c=>d+=c).on('end',()=>{try{console.log(JSON.parse(d)['$1']??'')}catch{console.log('')}})"
}

echo "== TLS identity =="
FP=$(openssl s_client -connect localhost:443 -servername localhost </dev/null 2>/dev/null \
  | openssl x509 -noout -fingerprint -sha256 2>/dev/null \
  | sed 's/.*=//; s/://g' | tr 'A-F' 'a-f')
[ "$FP" = "$PIN_FINGERPRINT" ] && pass "cert fingerprint matches the pin" \
  || fail "cert fingerprint mismatch: got $FP"

TLS12=$(curl -sk -o /dev/null -w '%{http_code}' --tls-max 1.2 "$BASE/health" 2>/dev/null)
[ "$TLS12" = "000" ] && pass "TLS 1.2 rejected (1.3-only)" \
  || fail "TLS 1.2 was accepted (got HTTP $TLS12)"

echo "== Health + auth-less access =="
HEALTH=$(curl -sk -o /dev/null -w '%{http_code}' "$BASE/health")
[ "$HEALTH" = "200" ] && pass "GET /health -> 200" || fail "GET /health -> $HEALTH"

NOAUTH=$(curl -sk -o /dev/null -w '%{http_code}' "$BASE/api/feed")
[ "$NOAUTH" = "401" ] && pass "GET /api/feed without token -> 401" \
  || fail "GET /api/feed without token -> $NOAUTH"

echo "== Login =="
LOGIN=$(curl -sk -X POST "$BASE/api/auth/login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"mis.river\",\"password\":\"$PASSWORD\"}")
ACCESS=$(json_get access_token <<< "$LOGIN")
REFRESH=$(json_get refresh_token <<< "$LOGIN")
if [ -n "$ACCESS" ] && [ -n "$REFRESH" ]; then
  pass "POST /api/auth/login -> tokens issued"
else
  fail "POST /api/auth/login -> $LOGIN"
fi

BADLOGIN=$(curl -sk -o /dev/null -w '%{http_code}' -X POST "$BASE/api/auth/login" \
  -H 'Content-Type: application/json' -d '{"username":"mis.river","password":"wrong"}')
[ "$BADLOGIN" = "401" ] && pass "wrong password -> 401" || fail "wrong password -> $BADLOGIN"

echo "== Authenticated + permission checks =="
ME=$(curl -sk "$BASE/api/auth/me" -H "Authorization: Bearer $ACCESS")
ROLE=$(json_get role_code <<< "$ME")
[ "$ROLE" = "FIELD_SUPERVISOR" ] && pass "GET /api/auth/me -> role_code FIELD_SUPERVISOR" \
  || fail "GET /api/auth/me -> $ME"

FEED=$(curl -sk -o /dev/null -w '%{http_code}' "$BASE/api/feed" -H "Authorization: Bearer $ACCESS")
[ "$FEED" = "200" ] && pass "GET /api/feed with token -> 200" || fail "GET /api/feed with token -> $FEED"

FORBIDDEN=$(curl -sk -o /dev/null -w '%{http_code}' "$BASE/api/users" -H "Authorization: Bearer $ACCESS")
[ "$FORBIDDEN" = "403" ] && pass "GET /api/users (no USER_MANAGE) -> 403" \
  || fail "GET /api/users (no USER_MANAGE) -> $FORBIDDEN"

echo "== Refresh + logout =="
REFRESHED=$(curl -sk -X POST "$BASE/api/auth/refresh" -H 'Content-Type: application/json' \
  -d "{\"refresh_token\":\"$REFRESH\"}")
NEW_ACCESS=$(json_get access_token <<< "$REFRESHED")
NEW_REFRESH=$(json_get refresh_token <<< "$REFRESHED")
[ -n "$NEW_ACCESS" ] && [ "$NEW_REFRESH" != "$REFRESH" ] && pass "POST /api/auth/refresh -> rotated" \
  || fail "POST /api/auth/refresh -> $REFRESHED"

LOGOUT=$(curl -sk -o /dev/null -w '%{http_code}' -X POST "$BASE/api/auth/logout" \
  -H 'Content-Type: application/json' -d "{\"refresh_token\":\"$NEW_REFRESH\"}")
[ "$LOGOUT" = "200" ] && pass "POST /api/auth/logout -> 200" || fail "POST /api/auth/logout -> $LOGOUT"

# REFRESH (the very first token, from login) was rotated away in step 1
# above and never used since — replaying it now must be caught as reuse.
REUSE=$(curl -sk -o /dev/null -w '%{http_code}' -X POST "$BASE/api/auth/refresh" \
  -H 'Content-Type: application/json' -d "{\"refresh_token\":\"$REFRESH\"}")
[ "$REUSE" = "401" ] && pass "replaying the rotated-away token -> 401" \
  || fail "replaying the rotated-away token -> $REUSE"

echo
if [ "$FAILS" -eq 0 ]; then
  echo "ALL SMOKE CHECKS PASSED"
  exit 0
else
  echo "$FAILS SMOKE CHECK(S) FAILED"
  exit 1
fi
