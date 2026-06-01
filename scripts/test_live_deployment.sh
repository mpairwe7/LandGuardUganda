#!/usr/bin/env bash
#
# Live Crane Cloud deployment configuration test — LandGuard Uganda.
#
# Black-box probes the deployed backend + frontend and asserts the
# OBSERVABLE configuration matches the intended target profile. The
# default profile is "demo" — the 25-Jun showcase baseline, where a
# mock blockchain, demo_mode=true, and an in-memory (fallback) cache
# are the CORRECT configuration. A "pilot" profile flips the relevant
# expectations toward the pilot/production contract.
#
# Writes a timestamped evidence bundle under
#   evidence/deployment-tests/<UTC>/{results.csv,README.md}
# and exits with the number of FAILED checks (0 = all green).
#
# All calls are read-only or idempotent — no record-mutating endpoints
# (no anchor flush, no demo rpc/nira toggles), no deploy/restart.
#
# USAGE
#   bash scripts/test_live_deployment.sh [--auth] [--posts] \
#        [--profile demo|pilot] [--out DIR] [--pace SECONDS]
#   BACKEND=https://be.cranecloud.io FRONTEND=https://fe.cranecloud.io \
#        bash scripts/test_live_deployment.sh --auth --posts
#
# LAYERS
#   A liveness/readiness   B config asserts   C security headers
#   D CORS                 E public GETs      F public POST verifiers (--posts)
#   G authenticated via X-Demo-Role (--auth)  H frontend
#   I no-egress confirmation

set -uo pipefail

BACKEND="${BACKEND:-https://landguard-backend-d1e66f33.renu-01.cranecloud.io}"
FRONTEND="${FRONTEND:-https://landguard-frontend-3d8aba74.renu-01.cranecloud.io}"
TIMEOUT="${TIMEOUT:-20}"
PACE="${PACE:-0.2}"
PROFILE=demo
RUN_AUTH=0
RUN_POSTS=0
OUT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --auth)    RUN_AUTH=1 ;;
    --posts)   RUN_POSTS=1 ;;
    --profile) PROFILE="${2:?--profile needs an argument}"; shift ;;
    --out)     OUT="${2:?--out needs an argument}"; shift ;;
    --pace)    PACE="${2:?--pace needs an argument}"; shift ;;
    -h|--help) grep -E '^#( |$)' "$0" | sed 's/^#\{1,\} \{0,1\}//'; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

case "$PROFILE" in demo|pilot) ;; *) echo "profile must be demo|pilot" >&2; exit 2 ;; esac
command -v jq >/dev/null 2>&1 && HAVE_JQ=1 || HAVE_JQ=0

TS="$(date -u +%Y%m%dT%H%M%SZ)"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTDIR="${OUT:-$REPO_ROOT/evidence/deployment-tests/$TS}"
mkdir -p "$OUTDIR"
CSV="$OUTDIR/results.csv"
echo "layer,method,path,expected,actual,latency_ms,ok,notes" > "$CSV"

PASS=0
FAIL=0
REQ_BODY="$(mktemp)"
REQ_HDR="$(mktemp)"
REQ_CODE="000"
REQ_MS="0"
trap 'rm -f "$REQ_BODY" "$REQ_HDR"' EXIT

# ---- helpers ---------------------------------------------------------------

csv_field() {
  local f="${1-}"
  if printf '%s' "$f" | grep -q '[",[:space:]]'; then
    f=${f//\"/\"\"}
    printf '"%s"' "$f"
  else
    printf '%s' "$f"
  fi
}

emit() { # layer method path expected actual latency ok notes
  printf '%s,%s,%s,%s,%s,%s,%s,%s\n' \
    "$(csv_field "$1")" "$(csv_field "$2")" "$(csv_field "$3")" \
    "$(csv_field "$4")" "$(csv_field "$5")" "${6:-}" "$7" "$(csv_field "${8-}")" >> "$CSV"
}

ok_pass() { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
ok_fail() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; }
mark()    { if [ "$1" = true ]; then ok_pass "$2"; else ok_fail "$2"; fi; }

do_req() { # method url [extra curl args...]  -> REQ_CODE, REQ_MS, REQ_BODY, REQ_HDR
  local method="$1" url="$2"; shift 2
  local w
  w=$(curl -sS -m "$TIMEOUT" -X "$method" -o "$REQ_BODY" -D "$REQ_HDR" \
        -w '%{http_code} %{time_total}' "$@" "$url" 2>/dev/null) || w="000 0"
  REQ_CODE="${w%% *}"
  local t="${w##* }"
  REQ_MS=$(awk "BEGIN{printf \"%.1f\", ${t:-0}*1000}")
  [ "$PACE" != "0" ] && sleep "$PACE"
  return 0
}

jqget() { # jq-filter (reads current REQ_BODY)
  if [ "$HAVE_JQ" = 1 ]; then jq -r "$1" "$REQ_BODY" 2>/dev/null; else cat "$REQ_BODY"; fi
}

hdr_val() { # header-name (reads current REQ_HDR)
  tr -d '\r' < "$REQ_HDR" | grep -i "^$1:" | head -1 | sed 's/^[^:]*: *//'
}

check_status() { # layer method path expected notes [extra curl args...]
  local layer="$1" method="$2" path="$3" exp="$4" notes="$5"; shift 5
  local base="$BACKEND"; [ "$layer" = frontend ] && base="$FRONTEND"
  do_req "$method" "$base$path" "$@"
  local ok=false; [ "$REQ_CODE" = "$exp" ] && ok=true
  mark "$ok" "$method $path → $REQ_CODE (expect $exp)"
  emit "$layer" "$method" "$path" "$exp" "$REQ_CODE" "$REQ_MS" "$ok" "$notes"
}

assert_field() { # layer label jq-filter expected notes   (reads current REQ_BODY)
  local layer="$1" label="$2" filt="$3" exp="$4" notes="$5"
  local act; act=$(jqget "$filt")
  local ok=false; [ "$act" = "$exp" ] && ok=true
  mark "$ok" "$label = ${act:-<empty>} (expect $exp)"
  emit "$layer" ASSERT "$label" "$exp" "${act:-<empty>}" "" "$ok" "$notes"
}

assert_in() { # layer label jq-filter notes expected...   (reads current REQ_BODY)
  local layer="$1" label="$2" filt="$3" notes="$4"; shift 4
  local act; act=$(jqget "$filt"); local ok=false e
  for e in "$@"; do [ "$act" = "$e" ] && ok=true; done
  mark "$ok" "$label = ${act:-<empty>} (expect one of: $*)"
  emit "$layer" ASSERT "$label" "$(IFS='|'; echo "$*")" "${act:-<empty>}" "" "$ok" "$notes"
}

echo "LandGuard live config test — profile=$PROFILE"
echo "  backend  = $BACKEND"
echo "  frontend = $FRONTEND"
echo

# ---- A. liveness / readiness ----------------------------------------------
echo "== A. liveness / readiness =="
check_status backend GET /healthz 200 ""
assert_field backend "/healthz:ok"  '.ok'  true ""
assert_field backend "/healthz:app" '.app' "landguard-backend" ""
check_status backend GET /readyz 200 ""
assert_field backend "/readyz:ok" '.ok' true ""
assert_field backend "/readyz:db" '.details.db' ok ""

# ---- B. config assertions (reuse the /readyz body fetched just above) ------
echo "== B. config assertions (profile=$PROFILE) =="
EXP_PROVIDER=mock;   [ "$PROFILE" = pilot ] && EXP_PROVIDER=sepolia
assert_field backend "/readyz:blockchain.provider" '.details.blockchain.provider' "$EXP_PROVIDER" "target profile=$PROFILE"
assert_field backend "/readyz:fraud_model.loaded"  '.details.fraud_model.loaded'  true ""
assert_field backend "/readyz:audit_chain.verified" '.details.audit_chain.verified' true ""
if [ "$PROFILE" = pilot ]; then
  assert_field backend "/readyz:redis" '.details.redis' ok "pilot expects a real Redis"
else
  assert_in backend "/readyz:redis" '.details.redis' "demo: in-memory fallback acceptable" ok fallback
fi
# demo router: 200 (demo on) for demo profile, 404 (gated off) for pilot.
EXP_DEMO_CODE=200; [ "$PROFILE" = pilot ] && EXP_DEMO_CODE=404
check_status backend GET /api/v1/demo/status "$EXP_DEMO_CODE" "demo on ⇒ APP_ENV != production"
if [ "$PROFILE" = demo ]; then
  assert_field backend "/api/v1/demo/status:demo_mode" '.demo_mode' true ""
fi

# ---- C. security headers ---------------------------------------------------
echo "== C. security headers =="
sec_headers() { # path
  local path="$1"
  do_req GET "$BACKEND$path"
  local name exp hv ok
  for pair in \
    "Strict-Transport-Security|max-age=31536000" \
    "X-Content-Type-Options|nosniff" \
    "X-Frame-Options|DENY" \
    "Referrer-Policy|strict-origin-when-cross-origin" \
    "Cross-Origin-Opener-Policy|same-origin" \
    "Permissions-Policy|camera=(self)"; do
    name="${pair%%|*}"; exp="${pair##*|}"
    hv="$(hdr_val "$name")"; ok=false
    printf '%s' "$hv" | grep -qiF "$exp" && ok=true
    mark "$ok" "$path $name"
    emit backend ASSERT "$path:header:$name" "$exp" "${hv:-<none>}" "" "$ok" ""
  done
  hv="$(hdr_val Server)"; ok=false; [ "$hv" = landguard ] && ok=true
  mark "$ok" "$path Server=${hv:-<none>}"
  emit backend ASSERT "$path:header:Server" "landguard" "${hv:-<none>}" "" "$ok" "must not leak uvicorn"
}
for p in /healthz /readyz /api/v1/verify/sample-qr-payload; do sec_headers "$p"; done

# ---- D. CORS ---------------------------------------------------------------
echo "== D. CORS =="
do_req OPTIONS "$BACKEND/api/v1/verify/title" \
  -H "Origin: $FRONTEND" -H "Access-Control-Request-Method: POST" \
  -H "Access-Control-Request-Headers: content-type"
ACAO="$(hdr_val access-control-allow-origin)"
ACAC="$(hdr_val access-control-allow-credentials)"
ok=false; [ "$ACAO" = "$FRONTEND" ] && ok=true
mark "$ok" "CORS preflight allow-origin = ${ACAO:-<none>}"
emit backend ASSERT "cors:preflight-allow-origin" "$FRONTEND" "${ACAO:-<none>}" "" "$ok" "allow-credentials=${ACAC:-<none>}"

do_req OPTIONS "$BACKEND/api/v1/verify/title" \
  -H "Origin: https://evil.example.com" -H "Access-Control-Request-Method: POST"
NEG="$(hdr_val access-control-allow-origin)"
ok=false; [ "$NEG" != "https://evil.example.com" ] && ok=true
mark "$ok" "CORS negative origin not reflected (http=$REQ_CODE, acao=${NEG:-<none>})"
emit backend ASSERT "cors:negative-origin" "not-reflected" "${NEG:-<none>} (http=$REQ_CODE)" "" "$ok" "disallowed origin must not be echoed"

# ---- E. public GETs --------------------------------------------------------
echo "== E. public read endpoints =="
check_status backend GET /metrics 200 "prometheus text"
check_status backend GET /openapi.json 200 ""
check_status backend GET /docs 200 "swagger ungated (ok for showcase)"
check_status backend GET "/api/v1/anchors?limit=2" 200 ""
do_req GET "$BACKEND/api/v1/anchors?limit=1"
BID="$(jqget '.items[0].batch_id')"
if [ -n "$BID" ] && [ "$BID" != null ]; then
  check_status backend GET "/api/v1/anchors/$BID" 200 "first batch by id"
fi
check_status backend GET /api/v1/verify/sample-qr-payload 200 ""
check_status backend GET /api/v1/parcels 401 "auth gate — no creds"
check_status backend GET /api/v1/titles  401 "auth gate — no creds"

# ---- F. public POST verifiers (idempotent) --------------------------------
if [ "$RUN_POSTS" = 1 ]; then
  echo "== F. public POST verifiers =="
  # Regression guard: whatever /sample-qr-payload advertises MUST itself
  # verify valid=true. This is the exact gap that returned title_not_found
  # when the seed didn't mint the advertised hero title.
  do_req GET "$BACKEND/api/v1/verify/sample-qr-payload"; SQR="$(jqget '.title_no')"
  do_req POST "$BACKEND/api/v1/verify/title" -H "Content-Type: application/json" \
    -d "{\"title_no\":\"$SQR\"}"
  V="$(jqget '.valid')"; R="$(jqget '.reason')"; AS="$(jqget '.anchor_status')"
  ok=false; { [ "$REQ_CODE" = 200 ] && [ "$V" = true ]; } && ok=true
  mark "$ok" "advertised sample $SQR verifies valid=$V anchor=$AS (must be true)"
  emit backend POST /api/v1/verify/title 200 "$REQ_CODE" "$REQ_MS" "$ok" "advertised sample $SQR: valid=$V anchor_status=$AS reason=$R — must verify true"

  do_req POST "$BACKEND/api/v1/verify/title" -H "Content-Type: application/json" \
    -d '{"title_no":"NOPE-NOT-A-TITLE/0000"}'
  V="$(jqget '.valid')"; R="$(jqget '.reason')"
  ok=false; { [ "$REQ_CODE" = 200 ] && [ "$V" = false ]; } && ok=true
  mark "$ok" "verify/title (bogus) http=$REQ_CODE valid=$V reason=$R"
  emit backend POST /api/v1/verify/title 200 "$REQ_CODE" "$REQ_MS" "$ok" "bogus title: valid=$V reason=$R (expect false/title_not_found)"

  do_req POST "$BACKEND/api/v1/ussd" -H "Content-Type: application/x-www-form-urlencoded" \
    --data 'sessionId=t1&serviceCode=*247%23&phoneNumber=%2B256700000000&text='
  B0="$(head -c 3 "$REQ_BODY")"
  ok=false; { [ "$REQ_CODE" = 200 ] && [ "$B0" = CON ]; } && ok=true
  mark "$ok" "ussd menu http=$REQ_CODE body0=$B0"
  emit backend POST /api/v1/ussd 200 "$REQ_CODE" "$REQ_MS" "$ok" "AT menu starts with: $B0"

  do_req POST "$BACKEND/api/v1/sms/verify" -H "Content-Type: application/x-www-form-urlencoded" \
    --data 'From=%2B256700000000&Body='
  ok=false; [ "$REQ_CODE" = 200 ] && ok=true
  mark "$ok" "sms/verify http=$REQ_CODE"
  emit backend POST /api/v1/sms/verify 200 "$REQ_CODE" "$REQ_MS" "$ok" "defensive help text"
fi

# ---- G. authenticated via X-Demo-Role -------------------------------------
if [ "$RUN_AUTH" = 1 ]; then
  echo "== G. authenticated (X-Demo-Role; dev-mode escape hatch) =="
  check_status backend GET /api/v1/parcels 200 "role=REGISTRAR" \
    -H "X-Demo-Role: REGISTRAR" -H "X-Demo-District: 3"
  # parcels result also drives the config inference below.
  PARCELS_CODE="$REQ_CODE"
  check_status backend GET /api/v1/titles 200 "role=REGISTRAR" \
    -H "X-Demo-Role: REGISTRAR" -H "X-Demo-District: 3"
  check_status backend GET /api/v1/admin/audit/verify/3 200 "role=AUDITOR" \
    -H "X-Demo-Role: AUDITOR"
  check_status backend GET /api/v1/fraud/score/PARCEL/notscored 404 "role=LAND_OFFICER (404=unscored ⇒ auth passed)" \
    -H "X-Demo-Role: LAND_OFFICER" -H "X-Demo-District: 3"
  check_status backend GET /api/v1/fraud/score/PARCEL/whatever 403 "role=CITIZEN (role gate must reject)" \
    -H "X-Demo-Role: CITIZEN" -H "X-Demo-District: 3"
  # Config inference: X-Demo-Role only works when APP_ENV != production.
  ok=false; [ "$PARCELS_CODE" = 200 ] && ok=true
  mark "$ok" "X-Demo-Role active ⇒ APP_ENV != production (demo build)"
  emit backend ASSERT "auth:x-demo-role-active" "grants-access(demo)" "parcels=$PARCELS_CODE" "" "$ok" "in production this header MUST be rejected"
  # Bug B watch (known 500 on the 20260528 run) — informational.
  do_req GET "$BACKEND/api/v1/fraud/reviews" -H "X-Demo-Role: LAND_OFFICER" -H "X-Demo-District: 3"
  ok=false; [ "$REQ_CODE" = 200 ] && ok=true
  mark "$ok" "fraud/reviews http=$REQ_CODE (Bug B watch — was 500 on 20260528)"
  emit backend GET /api/v1/fraud/reviews 200 "$REQ_CODE" "$REQ_MS" "$ok" "known Bug B: 500 on 20260528 run — app bug, not config"

  # Verifier end-to-end on a REAL anchored title (proves the public verify path
  # is correctly wired, independent of the stale sample-qr hint). Needs the
  # demo role to list a real title_no; the verify call itself is public.
  do_req GET "$BACKEND/api/v1/titles?limit=1" -H "X-Demo-Role: REGISTRAR" -H "X-Demo-District: 3"
  RTN="$(jqget 'if type=="array" then .[0].title_no else (.items[0].title_no // empty) end')"
  if [ -n "$RTN" ] && [ "$RTN" != null ]; then
    do_req POST "$BACKEND/api/v1/verify/title" -H "Content-Type: application/json" -d "{\"title_no\":\"$RTN\"}"
    RV="$(jqget '.valid')"; RA="$(jqget '.anchor_status')"
    ok=false; { [ "$REQ_CODE" = 200 ] && [ "$RV" = true ]; } && ok=true
    mark "$ok" "verify REAL title $RTN → valid=$RV anchor=$RA"
    emit backend POST /api/v1/verify/title 200 "$REQ_CODE" "$REQ_MS" "$ok" "real anchored title $RTN: valid=$RV anchor_status=$RA (proves verifier wired end-to-end)"
  fi
fi

# ---- H. frontend -----------------------------------------------------------
echo "== H. frontend =="
check_status frontend GET /api/health 200 ""
assert_field frontend "/api/health:app" '.app' "landguard-frontend" ""
check_status frontend GET / 200 "root serves"
do_req GET "$FRONTEND/"
BEHOST="$(printf '%s' "$BACKEND" | sed 's#https\?://##')"
if grep -qiF "$BEHOST" "$REQ_BODY"; then
  ok_pass "frontend HTML references backend host (direct-CORS baked)"
  emit frontend ASSERT "bundle:NEXT_PUBLIC_BACKEND_URL" "$BEHOST" "found-in-html" "" true "browser uses direct CORS path"
else
  printf '  INFO  baked backend URL not in landing HTML (Next.js inlines it into client chunks); direct CORS already confirmed via preflight\n'
  emit frontend ASSERT "bundle:NEXT_PUBLIC_BACKEND_URL" "$BEHOST" "not-in-initial-html" "" true "informational; CORS preflight confirms backend accepts FE origin"
fi

# ---- I. no-egress confirmation --------------------------------------------
echo "== I. no-egress confirmation =="
do_req GET "$FRONTEND/api/proxy-debug"
FW="$(jqget '.first_working')"
ok=false; if [ "$FW" = null ] || [ -z "$FW" ]; then ok=true; fi
mark "$ok" "frontend pod egress first_working=${FW:-<none>} (expect none)"
emit frontend ASSERT "proxy-debug:first_working" "null(no-egress)" "${FW:-<none>}" "" "$ok" "documented: RENU pods have no outbound egress; browser-direct CORS is the design"

# ---- README ----------------------------------------------------------------
write_readme() {
  local prov demo redis audit fraud total="$((PASS+FAIL))"
  do_req GET "$BACKEND/readyz"
  prov="$(jqget '.details.blockchain.provider')"
  redis="$(jqget '.details.redis')"
  audit="$(jqget '.details.audit_chain.verified')"
  fraud="$(jqget '.details.fraud_model.loaded')"
  do_req GET "$BACKEND/api/v1/demo/status"; demo="$(jqget '.demo_mode')"
  local target_line
  if [ "$PROFILE" = demo ]; then
    target_line="\`demo\` — 25-Jun showcase baseline (mock chain, demo_mode=true, in-memory cache are the CORRECT configuration)"
  else
    target_line="\`pilot\` — pilot/production contract (Sepolia + 3-of-5 multisig + DEMO_MODE=false + Redis + OIDC)"
  fi
  cat > "$OUTDIR/README.md" <<EOF
# Live deployment configuration test — Crane Cloud RENU-01

**Generated:** $TS
**Profile (target):** $target_line
**Backend:** \`$BACKEND\`
**Frontend:** \`$FRONTEND\`
**Result:** ${PASS} PASS / ${FAIL} FAIL (total ${total})
**Raw CSV:** [\`results.csv\`](./results.csv)
**Runner:** \`scripts/test_live_deployment.sh\` (read-only / idempotent; no deploy)

## Observed configuration (backend \`/readyz\` + \`/api/v1/demo/status\`)

| Knob | Live value | Demo-baseline expectation |
|---|---|---|
| \`blockchain.provider\` | \`${prov:-?}\` | \`mock\` |
| \`demo_mode\` | \`${demo:-?}\` | \`true\` |
| \`redis\` | \`${redis:-?}\` | in-memory \`fallback\` acceptable |
| \`fraud_model.loaded\` | \`${fraud:-?}\` | \`true\` |
| \`audit_chain.verified\` | \`${audit:-?}\` | \`true\` |

## Advisory — deltas from the pilot/production contract (NOT failures for the demo profile)

- \`blockchain.provider=mock\` → pilot wants \`sepolia\` + chain_id 11155111 + a deployed contract + 3-of-5 multisig.
- \`demo_mode=true\` → pilot wants \`false\`; then \`/api/v1/demo/*\` returns 404 and \`X-Demo-Role\` is rejected.
- \`redis=fallback\` → pilot wants a real Redis; today rate-limiting + idempotency are in-memory, per-pod, lost on restart.
- \`AUTH_MODE=dev\` (\`X-Demo-Role\` accepted) → pilot wants \`oidc\` via the NITA-U IdP.
- \`/docs\` + \`/openapi.json\` are ungated — fine for the showcase; optionally disable for hardened production.

## Crane Cloud env-var audit (authenticated — complete after \`cranecloud auth login\`)

> Secret VALUES must NEVER be written here (this file is committed to git).
> Report presence + dev-default-vs-real classification only.

| App | Key | Value (non-secret) / status | Matches manifest? |
|---|---|---|---|
| backend  | APP_ENV               | _TODO_                     | |
| backend  | DEMO_MODE             | _TODO_                     | |
| backend  | BLOCKCHAIN_PROVIDER   | _TODO_                     | |
| backend  | AUTH_MODE             | _TODO_                     | |
| backend  | MULTISIG_ENABLED      | _TODO_                     | |
| backend  | CORS_ALLOW_ORIGINS    | _TODO_                     | |
| backend  | JWT_HS256_SECRET      | _present? dev-default?_ (REDACTED) | |
| backend  | PII_ENCRYPTION_KEY    | _present? dev-default?_ (REDACTED) | |
| frontend | NEXT_PUBLIC_DEMO_MODE | _TODO_                     | |
| frontend | NEXT_PUBLIC_BACKEND_URL | _TODO_                   | |

## Reproduce

\`\`\`bash
bash scripts/test_live_deployment.sh --auth --posts
# against another deploy / profile:
BACKEND=https://be FRONTEND=https://fe \\
  bash scripts/test_live_deployment.sh --posts --profile pilot
\`\`\`
EOF
}
write_readme

echo
echo "=================================================="
echo " profile=$PROFILE   PASS=$PASS   FAIL=$FAIL   total=$((PASS+FAIL))"
echo " bundle: $OUTDIR"
echo "=================================================="
exit "$FAIL"
