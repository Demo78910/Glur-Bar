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
- PNG generation exists through canvas `toBlob` and a download link.
- No explicit Web Share API path was found in the inspected export flow.
- Save-to-Photos and LINE sharing remain untested on a physical iPhone.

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
