# Live deployment configuration test — Crane Cloud RENU-01

**Generated:** 20260601T135655Z
**Profile (target):** `demo` — 25-Jun showcase baseline (mock chain, demo_mode=true, in-memory cache are the CORRECT configuration)
**Backend:** `https://landguard-backend-d1e66f33.renu-01.cranecloud.io`
**Frontend:** `https://landguard-frontend-3d8aba74.renu-01.cranecloud.io`
**Result:** 59 PASS / 0 FAIL (total 59)
**Raw CSV:** [`results.csv`](./results.csv)
**Runner:** `scripts/test_live_deployment.sh` (read-only / idempotent; no deploy)

## Key findings (2026-06-01)

- **All 59 black-box checks pass** against the demo baseline — liveness, readiness, the six
  config knobs, security headers (3 paths), CORS (positive + negative), public reads, public
  POST verifiers, `X-Demo-Role` auth (+ a role-gate negative), frontend health, and no-egress.
- **Public verifier works end-to-end.** Real anchored titles `MITYANA/V1/20260001` and `…0002`
  return `valid=true, anchor_status=CONFIRMED` with a valid Merkle proof (leaf + siblings + root).
  The prior **Bug A** (seeded titles failing `title_pending_anchor`) is **resolved** on this deploy.
- **Bug B resolved.** `GET /api/v1/fraud/reviews` returns 200 (was 500 on the 2026-05-28 run).
- **One cosmetic nit (not a config fault):** `GET /api/v1/verify/sample-qr-payload` advertises
  `UG-MIT-T00007/2026`, but seeded titles are numbered `MITYANA/V1/2026000N`. Verifying the
  advertised sample returns `title_not_found` — the built-in sample QR is **stale** relative to the
  seed. Every *real* title verifies. Fix = point the sample hint at a seeded title (e.g. `MITYANA/V1/20260001`).
- **CORS correctly scoped.** Preflight from the frontend origin echoes it with
  `allow-credentials: true`; a disallowed origin gets HTTP 400 with no `access-control-allow-origin`.
- **No-egress architecture confirmed.** The frontend pod reaches neither the backend nor the
  internet (`/api/proxy-debug` → all fail, `first_working=null`); browser-direct CORS is the
  intended path and `NEXT_PUBLIC_BACKEND_URL` is baked into the client bundle at build.

## Observed configuration (backend `/readyz` + `/api/v1/demo/status`)

| Knob | Live value | Demo-baseline expectation |
|---|---|---|
| `blockchain.provider` | `mock` | `mock` |
| `demo_mode` | `true` | `true` |
| `redis` | `fallback` | in-memory `fallback` acceptable |
| `fraud_model.loaded` | `true` | `true` |
| `audit_chain.verified` | `true` | `true` |

## Advisory — deltas from the pilot/production contract (NOT failures for the demo profile)

- `blockchain.provider=mock` → pilot wants `sepolia` + chain_id 11155111 + a deployed contract + 3-of-5 multisig.
- `demo_mode=true` → pilot wants `false`; then `/api/v1/demo/*` returns 404 and `X-Demo-Role` is rejected.
- `redis=fallback` → pilot wants a real Redis; today rate-limiting + idempotency are in-memory, per-pod, lost on restart.
- `AUTH_MODE=dev` (`X-Demo-Role` accepted) → pilot wants `oidc` via the NITA-U IdP.
- `/docs` + `/openapi.json` are ungated — fine for the showcase; optionally disable for hardened production.

## Crane Cloud env-var audit (authenticated — complete after `cranecloud auth login`)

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

```bash
bash scripts/test_live_deployment.sh --auth --posts
# against another deploy / profile:
BACKEND=https://be FRONTEND=https://fe \
  bash scripts/test_live_deployment.sh --posts --profile pilot
```
