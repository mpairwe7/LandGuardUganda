# Live deployment configuration test — Crane Cloud RENU-01

**Generated:** 20260601T143247Z
**Profile (target):** `demo` — 25-Jun showcase baseline (mock chain, demo_mode=true, in-memory cache are the CORRECT configuration)
**Backend:** `https://landguard-backend-d1e66f33.renu-01.cranecloud.io`
**Frontend:** `https://landguard-frontend-3d8aba74.renu-01.cranecloud.io`
**Result:** 59 PASS / 0 FAIL (total 59)
**Raw CSV:** [`results.csv`](./results.csv)
**Runner:** `scripts/test_live_deployment.sh` (read-only / idempotent; no deploy)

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
