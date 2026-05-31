# LandGuard Uganda — Test Coverage Plan

**Status:** draft (2026-05-31). Maps every testable surface to scenario
classes, marks what exists today vs. gaps, and prioritises the regression
tests to add. Companion to [`CODEBASE_MAP.md`](./CODEBASE_MAP.md),
[`THREAT_MODEL.md`](./THREAT_MODEL.md), and [`AUDIT_PACKAGE.md`](./AUDIT_PACKAGE.md).

Legend: ✅ covered · 🟡 partial · ⬜ gap (proposed). Scenario classes per
surface: **H** happy-path · **E** edge/boundary · **N** negative/error ·
**S** security/abuse · **R** regression (pins a fixed bug).

---

## 0. Current coverage snapshot

| Layer | Suite | Files | Tests | Runs in |
|---|---|---|---|---|
| Backend | pytest | 17 | 54 fns (62 w/ params) | `ci.yml` Backend job |
| Frontend unit | vitest | 2 (Merkle only) | 21 | `ci.yml` Frontend job |
| Frontend e2e | Playwright | 5 (smoke/flows/mobile/a11y/sw-cache) | — | a11y in CI; smoke vs live |
| Contracts | Foundry | 3 (`*.t.sol`) | — | `ci.yml` Contracts job |
| Cross-language | Merkle parity | `contracts/test/merkle-parity.json` | 10 cases × 4 langs | CI (py/ts/sol/bash) |
| Probes/scripts | bash/python | `scripts/probe_*`, `verify_offline.py` | route + header sweeps | manual / evidence |

**Existing backend tests map to:** fraud rules (`test_fraud_rules`), the
`district_norm_z` feature (`test_features`), fail-closed gate
(`test_transfer_fraud_gate`), escalation-never-freezes (`test_escalation`),
human review (`test_fraud_review_workflow`), worker consumer name
(`test_worker_scaling`), prod-safety (`test_config_prod_safety`), audit chain +
tenant isolation (`test_audit_chain`), Merkle cross-language (`test_merkle_cross`),
anchor flush + breaker (`test_anchor_service`, `test_resilience`), NIRA mock
(`test_nira_mock`), security headers (`test_security_headers`), LIKE-escape
(`test_like_escape`), `/readyz` (`test_readyz_enriched`), public verifier
(`test_verify_endpoint`), USSD/SMS (`test_ussd`).

---

## 1. Domain — land records lifecycle

### 1.1 Parcels (`routers/parcels.py`, `util/geo.py`)
| # | Scenario | Class | Status | Test (existing / **proposed**) |
|---|---|---|---|---|
| P1 | Surveyor/Registrar creates parcel (valid GeoJSON, tenure, district) | H | ⬜ | **`test_parcels.py::create_ok`** |
| P2 | Create rejected for non-SURVEYOR/REGISTRAR role | S | ⬜ | **`::create_role_gated_403`** |
| P3 | Invalid geometry / self-intersecting polygon rejected (422) | N | ⬜ | **`::create_bad_geometry`** |
| P4 | Bad tenure/status enum rejected | N | ⬜ | **`::create_bad_enum`** |
| P5 | Geo overlap search returns overlapping ACTIVE parcels | H | 🟡 | overlap exercised via `test_fraud_rules` (geometry rule); **add `::search_geo_overlap`** |
| P6 | Get/list with district/status/owner filters + pagination bounds | H/E | ⬜ | **`::list_filters_and_paging`** |
| P7 | `parcel_id` with slash (`:path`) routes correctly | R | 🟡 | prod-fix shipped; **pin `::slash_in_parcel_id`** |
| P8 | area=0 / negative / huge area boundary | E | ⬜ | **`::area_boundaries`** |

### 1.2 Owners + PII crypto (`routers/owners.py`, `crypto.py`)
| O1 | Create owner: NIN AES-GCM encrypted at rest, `sha256(nin)` stored | H/S | ⬜ | **`test_crypto.py::nin_encrypt_roundtrip`** + **`test_owners.py::create_encrypts_nin`** |
| O2 | Lookup by `nin_hash` (never by raw NIN) | S | ⬜ | **`::lookup_by_nin_hash`** |
| O3 | AES-GCM auth-tag tamper → decrypt fails closed | S | ⬜ | **`test_crypto.py::tampered_ciphertext_rejected`** |
| O4 | KYC verify transitions PENDING→VERIFIED/REJECTED/EXPIRED | H | ⬜ | **`::kyc_status_transitions`** |
| O5 | Duplicate `nin_hash` UNIQUE violation → 409 | N | ⬜ | **`::duplicate_nin_conflict`** |

### 1.3 Titles (`routers/titles.py`)
| T1 | Registrar issues title → audit `TITLE_ISSUED` + Merkle proof embedded | H | 🟡 | merkle/anchor tested separately; **`test_titles.py::issue_embeds_proof`** |
| T2 | Issue role-gated to REGISTRAR | S | ⬜ | **`::issue_role_gated`** |
| T3 | Revoke title sets `revoked_at`/reason; verifier reflects it | H/R | ⬜ | **`::revoke_then_verify_invalid`** |
| T4 | Get/list filters; unknown title → 404 | H/N | ⬜ | **`::get_unknown_404`** |

### 1.4 Transfers (`routers/transfers.py`)
| X1 | Create transfer writes outbox row + audit `TRANSFER_INITIATED` | H | 🟡 | gate test creates transfers; **assert outbox row written** |
| X2 | **Approve is fail-closed**: unscored → scored synchronously; BLOCK → 409 | R | ✅ | `test_transfer_fraud_gate` (3) |
| X3 | Approve a clean transfer completes + flips parcel TRANSFERRED | H | ✅ | `test_transfer_fraud_gate::unscored_clean…` |
| X4 | Cannot transfer a FROZEN/DISPUTED parcel (409) | N | ⬜ | **`::transfer_frozen_parcel_409`** |
| X5 | Reject transfer sets REJECTED + audit | H | ⬜ | **`::reject_transfer`** |
| X6 | 503 when no score can be produced (fail-closed safety net) | E | 🟡 | logic present; **pin `::approve_503_when_unscorable`** |

### 1.5 Disputes (`routers/disputes.py`)
| D1 | File dispute (types OVERLAP/OWNERSHIP/BOUNDARY/FRAUD/ENCROACHMENT) | H | ⬜ | **`test_disputes.py::file_each_type`** |
| D2 | Resolve / dismiss transitions + role gating | H/S | ⬜ | **`::resolve_transitions`** |
| D3 | Auto-filed FRAUD dispute on affirm (link to review) | R | 🟡 | affirm path in `test_fraud_review_workflow`; **assert dispute row** |

---

## 2. Fraud subsystem (`fraud/`, `jobs/`)

| F1 | All 7 rules fire at thresholds + return explanation | H/E | ✅ | `test_fraud_rules` |
| F2 | `district_norm_z` computed (not constant 0.0); <5 samples → 0 | R | ✅ | `test_features` (2) |
| F3 | Scorer combiner: `60·ml + Σrules`, clamp 100, NONE/FLAG/BLOCK thresholds | H/E | ⬜ | **`test_scorer.py::thresholds`** + **`::ml_capped_at_60`** |
| F4 | Rules-only fallback when model joblib absent | E/R | ⬜ | **`::rules_only_without_model`** (prod ran rules-only before v0.2.5) |
| F5 | `SCORER_VERSION` bump → re-score creates new row + `FRAUD_RESCORED` | R | ⬜ | **`::rescore_on_version_change`** |
| F6 | Worker stream consume → persist + act | H | 🟡 | `_act_on_score` via `test_fraud_review_workflow`; **add stream path** |
| F7 | **Durable outbox sweep** scores PENDING jobs; retry/backoff; idempotent | R | 🟡 | gate covers sync path; **`test_outbox_sweep.py`** for `sweep_scoring_outbox` |
| F8 | Outbox: Redis-down at create → still scored via sweep | R/S | ⬜ | **`::redis_down_eventually_scored`** |
| F9 | Review queue: FLAG/BLOCK→PENDING_REVIEW, NONE→none, no auto-freeze | R | ✅ | `test_fraud_review_workflow` (3) |
| F10 | Affirm→FROZEN+dispute (human only); dismiss→closed; double-affirm 409 | H/N | 🟡 | affirm/dismiss ✅; **add already-reviewed 409** |
| F11 | **Escalation never freezes**; idempotent; stamps `escalated_at` | R | ✅ | `test_escalation` (2) |
| F12 | Appeals: file → resolve UPHELD unfreezes parcel; DENIED keeps; 4-eyes (resolver ≠ affirmer) | H/S | ⬜ | **`test_appeals.py`** |
| F13 | Parity audit: report shape + `FRAUD_PARITY_BREACH` on >1.5× mean | H/R | ⬜ | **`test_parity.py::breach_emits_event`** |
| F14 | Scheduler: leader-lock single-fires; escalation hourly cadence | E | ⬜ | **`test_scheduler.py::leader_lock`** |
| F15 | Worker consumer name is per-process | R | ✅ | `test_worker_scaling` |

---

## 3. Audit ledger + Merkle (`audit/`)

| A1 | Append-under-lock; per-tenant hash chain `sha256(prev+payload)` | H | ✅ | `test_audit_chain` |
| A2 | Tamper detection: mutate a row → verifier reports first corrupt seq | S | ✅ | `test_audit_chain` |
| A3 | Tenant isolation: districts don't cross-link chains | S | ✅ | `test_audit_chain` |
| A4 | Right-to-erasure tombstone (`erasure_tombstone`) honored downstream | S | ⬜ | **`test_erasure.py`** (DPPA-2019) |
| A5 | Dual Merkle: SHA-256 leaf ↔ keccak tree bridge `keccak(sha256_hex)` | H | ✅ | `test_merkle_cross` (7) |
| A6 | Cross-language parity: Python = TS = Solidity = bash | R | ✅ | `merkle-parity.json` (10×4) + `MerkleParity.t.sol` |
| A7 | Merkle edge: single leaf, odd/even counts, empty tree | E | 🟡 | fixture covers canonical; **add 1-leaf/empty** |
| A8 | Offline verifier reconstructs root w/o backend | H | ✅ | `verify_offline.py --parity` (CI) |

---

## 4. Blockchain anchor + custody (`blockchain/`, `contracts/`)

| B1 | Flush triggers: ≥100 events OR ≥5 min | H/E | 🟡 | `test_anchor_service`; **add time-trigger** |
| B2 | `commitBatch` → status PENDING→SUBMITTED→CONFIRMED | H | 🟡 | `test_anchor_service`; **add full status walk** |
| B3 | Circuit breaker open/half-open/closed; off-chain continues when RPC down | S/R | ✅ | `test_resilience` |
| B4 | On-chain proof verify (`LandRegistryAnchor.verifyProof`) | H | ✅ | `LandRegistryAnchor.t.sol` + `test_anchor_service` |
| B5 | Multisig 3-of-5 threshold; <3 rejected; signer set enforced | S | ✅ | `MultiSigRegistrar.t.sol` |
| B6 | Client parity: mock vs anvil vs sepolia same interface | E | ⬜ | **`test_blockchain_clients.py::interface_parity`** |
| B7 | Revert/failed tx → status FAILED/REVERTED, no false confirm | N | ⬜ | **`::failed_tx_status`** |

---

## 5. Identity / NIRA (`nira/`)

| N1 | Mock NIN verify returns realistic demographics | H | ✅ | `test_nira_mock` |
| N2 | Cache hit within TTL; expiry re-queries | E | ⬜ | **`test_nira_cache.py::ttl`** |
| N3 | Breaker opens on repeated NIRA failure; falls back to mock | S/R | ⬜ | **`::breaker_fallback`** |
| N4 | Live client request/response mapping (when 2026 spec lands) | H | ⬜ | **`test_nira_live.py`** (blocked on spec) |
| N5 | NIN never logged in plaintext (phone sha256 too) | S | ⬜ | **`::no_plaintext_pii_in_logs`** |

---

## 6. Public access — verify + USSD/SMS (`routers/verify.py`, `ussd.py`)

| V1 | Online verify: valid title → on-chain anchor + proof | H | ✅ | `test_verify_endpoint` |
| V2 | Offline-bridged verify (batch_id + leaf + siblings) | H | ✅ | `test_verify_endpoint` |
| V3 | Unknown/revoked title → valid:false (not 500) | N/R | 🟡 | seeded-title prod-fix; **pin `::unknown_title_valid_false`** |
| V4 | Verify rate-limit 20/min/IP → 429 | S | ⬜ | **`test_rate_limits.py::verify_429`** |
| V5 | USSD menu state machine (verify / parcel status / help) | H | ✅ | `test_ussd` |
| V6 | SMS inbound verify gateway | H | ✅ | `test_ussd` |
| V7 | USSD/SMS hash msisdn (no raw phone stored/logged) | S | 🟡 | **assert `sha256(msisdn)` only** |
| V8 | USSD rate-limit 10/min | S | ⬜ | **`::ussd_429`** |
| V9 | Self-verification never blocked even if subject of open fraud review | S | ⬜ | **`::self_verify_not_blocked`** (Charter §8) |

---

## 7. Auth, security, middleware (`auth/`, `middleware/`, `config.py`)

| AU1 | JWT HS256 verify: valid/expired/bad-sig/wrong-iss-aud | H/N/S | ⬜ | **`test_jwt_auth.py`** |
| AU2 | OIDC RS256 path (JWKS) | H | ⬜ | **`::oidc_rs256`** |
| AU3 | `require_role` 403 for wrong role; ADMIN bypass | S | 🟡 | exercised indirectly; **direct test** |
| AU4 | `X-Demo-Role` works in non-prod, ignored when token present | S | ⬜ | **`::demo_role_nonprod_only`** |
| AU5 | **prod-safety** rejects dev JWT/PII/mock-chain/AUTH_MODE=dev/DEMO/**Anvil key**/single-signer | R | ✅ | `test_config_prod_safety` (3) |
| AU6 | Security headers (HSTS/CSP/X-Frame/COOP/Referrer/Permissions; Server=landguard) | R | ✅ | `test_security_headers` (5) |
| AU7 | LIKE-injection escape (`%`,`_`,`\`) | R | ✅ | `test_like_escape` (3) |
| AU8 | Idempotency-Key replay returns cached response (no double-effect) | S/R | ⬜ | **`test_idempotency.py`** |
| AU9 | Rate-limit tiers anon10/auth60/admin300 → 429 | S | ⬜ | **`test_rate_limits.py`** |
| AU10 | CORS allowed origin passes, others blocked | S | ⬜ | **`test_cors.py`** |
| AU11 | Request-ID propagation + in error envelope | E | 🟡 | header test touches it; **assert on 500 path** |
| AU12 | Multi-tenant: district_id from claims scopes reads; cross-tenant denied | S | 🟡 | audit isolation ✅; **add API-level cross-tenant** |

---

## 8. Health / observability (`routers/health.py`, `tracing.py`)

| H1 | `/healthz` 200 liveness | H | ✅ | `test_readyz_enriched` neighbourhood |
| H2 | `/readyz` aggregates db/redis/blockchain/fraud_model/audit_chain; 503 when critical down | H/N | ✅ | `test_readyz_enriched` (3) |
| H3 | `fraud_model.loaded` reflects baked artifact (prod) | R | ⬜ | **`::readyz_model_loaded`** (pins v0.2.5 bake) |
| H4 | `/metrics` Prometheus exposition; fraud counters increment | H | ⬜ | **`test_metrics.py`** |

---

## 9. Frontend (`frontend/src`, `e2e/`)

| FE1 | Merkle proof/verify util parity with backend | R | ✅ | vitest `merkle*.test.ts` (21) |
| FE2 | All routes load: no console/page errors, no failed API (anon + role-gated 401s tolerated) | R | ✅ | `e2e/smoke.spec.ts` (10 routes) |
| FE3 | Accessibility: 0 critical/serious axe violations on 4 pages | R | ✅ | `e2e/accessibility.spec.ts` |
| FE4 | Mobile layout (Pixel 5) + hamburger drawer | H | ✅ | `e2e/mobile.spec.ts` |
| FE5 | Happy-path flows (verify, explore drill-down) | H | ✅ | `e2e/flows.spec.ts` |
| FE6 | **SW network-first; no stale-shell `anchor_breaker` TypeError; /sw.js=landguard-v2** | R | ✅ | `e2e/sw-cache.spec.ts` (3, new) |
| FE7 | `ChainStatusBeacon` renders live/queued/down from `/readyz` shape | R | 🟡 | covered by FE6; **add unit test w/ mocked details** |
| FE8 | API client: idempotency-key header, token attach, error mapping | H/N | ⬜ | **`src/__tests__/api.test.ts`** |
| FE9 | Zustand stores (chain status, locale) transitions | H | ⬜ | **store unit tests** |
| FE10 | Offline verify from SW cache (proof SWR) | S | ⬜ | **e2e offline context** |
| FE11 | Role dashboards render with mocked auth (officer/registrar/auditor/citizen) | H | 🟡 | smoke hits anon (401); **add authed render** |

---

## 10. Deploy / CI / migrations

| C1 | Migrations idempotent across warm restarts (ALTER re-run swallowed) | R | ✅ | verified manually; **pin `test_migrations.py::idempotent`** |
| C2 | Backend image bakes the fraud model (`train_fraud_model.py` in build) | R | 🟡 | CI Docker-build verify; **assert joblib present** |
| C3 | Frontend image builds on bun 1.3 (`groupadd`/`useradd`) | R | ✅ | CI Docker build verify (frontend) |
| C4 | `assert_prod_safety` blocks dev defaults at startup | R | ✅ | `test_config_prod_safety` |
| C5 | Tag push → build SHA-image → auto Crane Cloud deploy | H | 🟡 | exercised on every release; **smoke the deploy workflow output** |
| C6 | Live `/readyz` green post-deploy (db/audit-chain/model) | R | 🟡 | manual curl; **scripted prod probe in `evidence/`** |

---

## 11. Prioritised gap backlog (regression tests to add)

**P0 — pins this session's fixes / load-bearing invariants**
- F7/F8 `test_outbox_sweep.py` — durable scoring + Redis-down-eventually-scored (pins G1/G8).
- F4 scorer rules-only fallback (the prod state before v0.2.5).
- H3/C2 readyz `fraud_model.loaded` + joblib baked (pins v0.2.6 deploy fix).
- X4 transfer-on-FROZEN-parcel 409.

**P1 — security & money-path negatives**
- AU1/AU2 `test_jwt_auth.py`; AU8 idempotency replay; AU9/V4/V8 rate-limit 429s; AU10 CORS.
- O1–O3 PII crypto roundtrip + tamper; A4 erasure tombstone.
- F12 appeals (4-eyes + unfreeze); F13 parity breach event.
- V9 self-verify-never-blocked (Charter §8).

**P2 — breadth & maintainability**
- Router CRUD suites: parcels/owners/titles/disputes (P1–P8, O4–O5, T1–T4, D1–D3).
- F3 scorer combiner/thresholds; F14 scheduler leader-lock; N2/N3 NIRA cache+breaker.
- B6/B7 blockchain client parity + failed-tx; A7 Merkle edge cases.
- FE7–FE11 frontend unit (api client, stores, beacon) + authed dashboards.

---

## 12. How to run everything

```bash
# Backend (Python 3.12 — asyncpg 0.29 fails on 3.13)
cd backend && uv run pytest -q && uv run ruff check app tests

# Cross-language Merkle parity
uv run --project backend python scripts/verify_offline.py --parity contracts/test/merkle-parity.json

# Frontend unit + e2e
cd frontend && bun run test
BASE_URL=http://localhost:3031 bunx playwright test            # local
BASE_URL=https://landguard-frontend-3d8aba74.renu-01.cranecloud.io \
  bunx playwright test smoke.spec.ts sw-cache.spec.ts          # against live deploy

# Contracts
cd contracts && forge test -vvv

# Live endpoint sweep + security-headers probe
bash scripts/probe_security_headers.sh <backend-url>
```

**Coverage targets (proposed):** backend ≥85% line (pytest-cov already wired,
`--cov=app`); frontend critical-path components ≥70%; contracts 100% of
custodial branches; every fixed production bug carries an R-class regression
test before its release tag.
