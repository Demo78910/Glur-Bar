# GLUR.BAR — Production Readiness Audit & Staging Implementation Log
Date: 2026-12-10
Repository: Demo78910/Glur-Bar
Working branch: development/ops-integrity-hardening-20261210
Base branch: staging/glur-bar-operations-20261206

## Safety and environment
- Audited the current Staging application and Supabase database.
- Supabase Staging: GLUR-BAR-STAGING (`kjgbhvdisgroxoypqytm`), ACTIVE_HEALTHY, PostgreSQL 17.11.
- Production project Glur-Bar (`zkicghxgfuybwfnwxlfg`) is INACTIVE/paused and was not accessed or modified.
- Current Staging frontend hardcodes the Staging Supabase URL. Its TEST/LIVE shop selector changes tenant IDs inside that same Staging project; it does not connect to the separate Production project.
- No table data was reset, deleted, truncated, or overwritten.

## Staging data footprint at audit time
- 32 public business tables; all 32 have RLS enabled.
- 26 migrations were applied before this work; new migration `20261209195133_glur_integrity_hardening_20261210` is now applied.
- TEST shop scope contains 66 stock rows, 58 recipes, 120 stock-recipe ingredient rows, and 66 non-stock ingredient rows.
- All 66 stock rows had quantity 0 at audit time.
- One Auth user and one Owner membership exist in TEST.
- Sales, sale items, stock movements, receipts, daily closings, and expenses had zero rows.
- Zero-result reconciliation checks are not operational proof while transaction tables are empty.

## Existing functionality found
- Quick Sale supports a multi-menu cart and uses `glur_record_sales_batch`.
- Standard priced sales use request keys, advisory locks, stock row locks, ingredient deductions, cost snapshots, and stock movement rows.
- Stock receiving uses a transactional RPC and records receipt, movement, and cost history.
- Daily closing records summary values and stock snapshots.
- Monthly/closing report code includes PNG and XLSX export paths.
- RLS is enabled on all current public business tables; no public-schema RLS policy targets `anon`.
- No critical Supabase advisor findings were reported.

## Implemented on Staging
Migration: `20261209195133_glur_integrity_hardening_20261210`
Repository migration file: `supabase/migrations/20261209195133_glur_integrity_hardening_20261210.sql`

1. **Business-day alignment:** `glur_close_business_day` now assigns non-backdated sales using Bangkok time minus three hours, matching the 03:00–02:59 business day used by monthly reporting.
2. **Server-side sales permission:** `glur_record_sale_priced` now checks `glur_stock_allowed(p_shop_id, 'sales_create')`. The multi-menu batch RPC delegates to this function.
3. **Custom Cocktail stock ledger:** `glur_record_custom_cocktail_v2` now checks `sales_create`, records each ingredient deduction in `glur_sale_ingredients`, and inserts a linked `glur_stock_movements` row in the same transaction.

### Post-migration verification
- Read-back confirms all three updated function definitions are present.
- Static checks return true for the standard sale permission guard, custom sale permission guard, custom sale stock-ledger insert, and 03:00 closing cutoff.
- A date-boundary SQL probe confirms 00:30 and 02:59 Bangkok belong to the previous business date, while 03:00 belongs to the current date.
- Critical Supabase advisor findings: none.
- Existing business data counts remained unchanged: 66 stock rows, 58 recipes, 0 sales, 0 stock movements, 0 receipts, 0 daily closings.

## Additional TEST implementation — 2026-12-10

Migration: `20261209195757_glur_custom_cocktail_idempotency`
Repository migration file: `supabase/migrations/20261209195757_glur_custom_cocktail_idempotency.sql`

1. Added a private-by-permission idempotency request ledger with RLS enabled and no direct client table grants.
2. Added an 8-argument Custom Cocktail RPC requiring a request UUID. It hashes the full sale payload, serializes retries with an advisory transaction lock, returns the original sale ID for an exact retry, and rejects reuse of a key with a different payload.
3. Revoked authenticated execution of the legacy 7-argument Custom Cocktail worker. The new SECURITY DEFINER entry point calls that worker transactionally and attaches the request key to the sale.
4. Updated the frontend to persist a pending request key in session storage until a successful response, so a network retry does not create another sale.
5. Locked this Staging frontend build to the TEST shop ID, added a Supabase project-URL identity guard, removed the TEST/LIVE switch, and removed the LIVE-to-TEST cross-tenant recipe import/clone controls from this build.
6. Applied the migration to Staging only. Production was not accessed or modified.

### Verification
- Staging project remains `ACTIVE_HEALTHY`.
- Migration ledger reports version `20261209195757` applied.
- The 7-argument worker is no longer executable by `authenticated`; the 8-argument idempotent RPC is executable by `authenticated`.
- The idempotency ledger has RLS enabled and no direct grants to `anon` or `authenticated`.
- A rollback-only SQL probe called the new RPC twice with the same request key and identical payload; both calls returned the same sale ID. The probe transaction was deliberately rolled back, leaving no test sale or stock movement.
- TEST sales, stock movements, and idempotency ledger row counts remain unchanged after the probe.
- A rollback-only end-to-end database scenario passed on TEST: stock receipt (including retry), Quick Sale batch (including retry), stock deduction, profit report totals, daily close, closing stock snapshot, and daily stock reconciliation all matched expected values.
- The QA scenario used the existing TEST recipe `818 Tequila Blanco Shot` and was rolled back. Follow-up counts confirm 0 TEST sales, sale items, sale ingredients, stock movements, receipts, daily closings, and idempotency request rows.
- Full browser/device E2E testing and the seven-day continuity run remain outstanding.

## iPhone PNG sharing implementation — 2026-12-10

- Added `glurDeliverPng` as the single PNG delivery path for both daily and monthly closing reports.
- On browsers that support file sharing, the helper creates an `image/png` File and calls the native share sheet. The user can select LINE or Save Image from iOS.
- If file sharing is unavailable or blocked, it falls back to downloading the PNG.
- The report buttons now say “แชร์ / บันทึกภาพ” and the screen explains the iPhone share workflow.
- This is implemented in the development branch only at this point. Physical iPhone verification is still required before marking it complete.

## SECURITY DEFINER permission review — 2026-12-10

- Reviewed the exposed SECURITY DEFINER routines using their actual definitions, grants, and authorization paths rather than revoking all authenticated execution indiscriminately.
- Found two member-permission RPCs that relied on SQL three-valued logic for a role comparison without an explicit missing-identity guard: `glur_get_member_permissions` and `glur_set_member_permissions`.
- Added explicit `auth.uid() IS NULL` rejection to both functions. Their existing Owner/Manager role checks and manager permission-ceiling checks remain unchanged.
- Verified the legitimate TEST Owner can still read their own permission view, while both functions reject calls when the JWT subject is absent.
- The generic Supabase SECURITY DEFINER lint warning remains for authenticated-callable routines. These functions require a per-function decision; a blanket revoke would break intended workflows. Continue the review before any Production promotion.

## Reusable TEST regression suite — 2026-12-10

- Added `supabase/tests/glur_test_operations_rollback.sql` as a repeatable, rollback-only operations test.
- The script dynamically selects a TEST Owner and an active one-stock-ingredient recipe; it does not hardcode a user UUID or depend on a particular recipe name.
- It verifies receipt idempotency, Quick Sale batch idempotency, Custom Cocktail idempotency, rejection of changed-payload key reuse, stock deductions, profit-report revenue/transaction deltas, daily stock reconciliation, and expected ledger row deltas.
- Executed the exact committed SQL file against GLUR-BAR-STAGING successfully. All test writes were rolled back before the script returned.
- This is a database regression probe, not a replacement for browser/iPhone tests or the required seven-day continuity run.

## Remaining blockers

### P0 — Environment boundary
- Staging build currently connects only to the Staging Supabase project, even when the shop selector displays LIVE.
- LIVE shop scope has no rows in Staging, and the toggle does not switch the Supabase project URL.
- The switch to LIVE does not verify a LIVE membership before changing the label/scope.
- Required: make the Staging build TEST-only and configure Production separately. Never display LIVE while connected to Staging.

### P0 — End-to-end authorization tests
- Database functions now enforce `sales_create` on standard and custom sales.
- Still required: authenticated direct-RPC tests for a member without `sales_create`, plus tests for every sensitive SECURITY DEFINER workflow and role.

### P1 — Custom Cocktail idempotency
- Custom Cocktail still lacks a request key and duplicate guard. Add an idempotent request-key flow before treating it as production-safe.

### P1 — Historical inventory snapshots
- Daily closing records stock snapshots.
- Monthly reporting explicitly warns that current stock is not a historical month-end balance; some opening balances are estimates.
- Historical reports must label estimates and must not claim completeness without verified snapshots or ledger evidence.

### P1 — iPhone PNG save/share
- PNG generation exists through canvas `toBlob`.
- Added a shared PNG delivery helper that uses the Web Share API with a `File` when supported, allowing the iPhone share sheet to offer LINE and Save Image; otherwise it falls back to a normal PNG download.
- Wired both daily closing and monthly PNG reports through this helper.
- Physical iPhone testing of the share sheet, LINE handoff, Save Image, and fallback download remains outstanding.

### P1 — Seven-day continuity and reconciliation
- No sales/receipt/closing transactions existed in Staging at audit time.
- The mandatory seven-day scenario has not been run.
- Must test sales totals, costs, inventory movement, closing snapshots, reversals, monthly aggregation, duplicate prevention, and report-image parity using isolated test data.

### P2 — Advisor cleanup
- 45 authenticated-executable SECURITY DEFINER functions were flagged for review; each must have explicit authorization checks.
- 12 multiple-permissive-policy performance warnings and 39 unindexed foreign-key findings were reported.
- Auth leaked-password protection is disabled.
- No critical advisor findings were reported. Warnings are not automatically vulnerabilities; review each function and policy before changing grants.

## Next implementation sequence
1. Make the Staging frontend TEST-only and separate the Production build configuration.
2. Add Custom Cocktail request-key idempotency.
3. Review every exposed SECURITY DEFINER function against the permission matrix.
4. Add reconciliation checks across sales, sale ingredients, stock movements, receipts, balances, and closing snapshots.
5. Distinguish verified historical snapshots from estimated balances in every report.
6. Implement and test iPhone image saving/sharing.
7. Run controlled seven-day scenario tests and regression/security tests.
8. Prepare a Production proposal only after all acceptance criteria pass.

## Release decision
**NOT PRODUCTION READY.** Staging integrity fixes are partially implemented and statically verified. Authenticated end-to-end tests, iPhone testing, and the seven-day continuity test remain incomplete. Production remains untouched.
