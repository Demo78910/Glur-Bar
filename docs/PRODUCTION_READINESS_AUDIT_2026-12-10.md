# GLUR.BAR — Production Readiness Audit
Date: 2026-12-10
Repository: Demo78910/Glur-Bar
Audit branch: development/ops-integrity-hardening-20261210
Audit base: staging/glur-bar-operations-20261206

## Scope and safety
- Initial inspection was read-only. After confirming the issues, one additive/replace-only migration was applied to Supabase Staging and recorded in migration history.
- No data rows were reset, deleted, truncated, or overwritten. No Production operations were performed.
- Applied Staging migration: `20261209195133_glur_integrity_hardening_20261210`.
- Supabase Staging project: GLUR-BAR-STAGING (`kjgbhvdisgroxoypqytm`), ACTIVE_HEALTHY, PostgreSQL 17.11.
- Production project: Glur-Bar (`zkicghxgfuybwfnwxlfg`), INACTIVE/paused; not accessed or modified.
- The current Staging frontend hardcodes the Staging Supabase URL. Do not treat its LIVE shop selector as a connection to the separate Production project.

## Current Staging data footprint
- 32 public business tables; all 32 have RLS enabled.
- 26 applied migrations, latest version `20261206125334`.
- 66 stock master rows, 58 recipe rows, 120 stock recipe ingredient rows, 66 non-stock recipe ingredient rows.
- The populated records belong to the TEST shop scope. The LIVE shop scope has no stock or recipe rows in this Staging project.
- All 66 stock rows currently have quantity 0.
- 1 Auth user and 1 shop membership exist; the membership is Owner in TEST.
- Sales, sale items, stock movements, receipts, daily closings, expenses, and activity audit currently have 0 rows.
- Therefore SQL consistency checks returning zero mismatches are not proof of operational correctness: there are no transactions in these ledgers to reconcile yet.

## Confirmed strengths
- Quick Sale UI supports multi-menu carts and calls the atomic `glur_record_sales_batch` RPC.
- Standard priced sale RPC has a request-key idempotency lock, stock row locks, ingredient deduction, cost snapshots, sale-item rows, and stock movement rows.
- Receiving RPC locks stock and records receipt, movement, and cost history in one transaction.
- Daily closing records summary fields and stock snapshot rows.
- Monthly report and closing-report export code exists; PNG and XLSX paths are present.
- RLS is enabled on all current public business tables; no public-schema RLS policy targets `anon`.
- No critical Supabase advisor issues were reported in the audit.

## Blocking findings

### P0 — Environment boundary is not real project separation
- `index.html` hardcodes `https://kjgbhvdisgroxoypqytm.supabase.co` for the client.
- TEST and LIVE are selected by changing `GLUR_SHOP_ID` between two shop UUIDs inside that same Staging project.
- The LIVE shop scope has no rows in this Staging project. Switching the label to LIVE does not connect to the separate Production Supabase project.
- The mode toggle verifies TEST Owner membership when entering TEST, but does not verify membership in the LIVE shop before switching to LIVE.
- Required action: make the Staging build TEST-only (or make the environment explicit and fail closed); Production must have a separately configured production build/client. Never show LIVE while still connected to Staging.

### RESOLVED IN STAGING — Business-day cutoff differs between closing and reports
- Applied the canonical 03:00 Bangkok cutoff to `glur_close_business_day` in migration `20261209195133_glur_integrity_hardening_20261210`.
- Definition read-back confirmed the new expression. Transaction-level testing is still pending.
- `glur_close_business_day` assigns non-backdated sales using Bangkok calendar date.
- Monthly/profit reporting derives the business day using Bangkok time minus 3 hours (03:00–02:59 business day).
- Sales between 00:00 and 02:59 can therefore be assigned to different business dates by closing versus monthly reports.
- Required action: centralize the Asia/Bangkok 03:00 business-date calculation and use it consistently in closing, daily, weekly, monthly, and reconciliation paths.

### PARTIALLY RESOLVED IN STAGING — Custom Cocktail stock movement ledger
- Updated `glur_record_custom_cocktail_v2` to insert one linked `sale` movement per stock ingredient in the same transaction.
- Updated the RPC to enforce `sales_create` server-side.
- Read-back confirmed the function definition. Authenticated end-to-end transaction testing is still pending.

### P0 — Custom Cocktail does not write stock movement ledger (historical defect)
- `glur_record_custom_cocktail_v2` deducts quantities from `glur_stock` and creates sale/ingredient rows.
- It does not insert corresponding `glur_stock_movements` rows.
- No stock/sales/receipt trigger was found that would create the missing movements automatically.
- Required action: write a movement row for every deducted ingredient inside the same transaction, link it to the new sale ID, and test reconciliation.

### PARTIALLY RESOLVED IN STAGING — Server-side sales permission enforcement
- Updated `glur_record_sale_priced` and `glur_record_custom_cocktail_v2` to call `glur_stock_allowed(p_shop_id, 'sales_create')`.
- The multi-menu batch RPC delegates each line to `glur_record_sale_priced`, so it inherits the server-side permission check.
- Direct authenticated RPC testing for a member without `sales_create` is still pending.

### P0 — Server-side sales permission enforcement is incomplete (remaining audit context)
- `glur_record_sale_priced` and `glur_record_custom_cocktail_v2` check shop membership but do not check the `sales_create` permission.
- Frontend navigation/control hiding is not a security boundary; a shop member can call exposed RPCs directly.
- Required action: enforce the permission server-side using the existing permission helper, and verify the role/permission matrix with direct RPC tests.

### P1 — Custom Cocktail lacks idempotency key
- Standard Quick Sale has per-line request keys.
- Custom Cocktail RPC has no request key or duplicate guard.
- Required action: add a request key to the custom sale flow and enforce idempotency in the database.

### P1 — Report snapshot limitations
- Daily closing stores a stock snapshot.
- Monthly report explicitly returns current stock and warns that current balance is not a historical month-end balance.
- Some monthly opening quantities are reconstructed estimates rather than verified historical snapshots.
- Required action: label estimates clearly; use verified snapshots/ledger-derived balances for historical balances and block a “complete” status when evidence is missing.

### P1 — Image export on iPhone is unverified
- PNG generation exists via canvas `toBlob` and a download link.
- No explicit Web Share API path was found in the inspected export code.
- Save-to-Photos and LINE sharing have not been tested on an actual iPhone.
- Required action: implement/test the iOS save/share experience; do not mark acceptance complete based on desktop download tests.

## Security and database advisor notes
- All 32 public tables have RLS enabled.
- No `anon` RLS policies were found.
- `anon` cannot execute the inspected SECURITY DEFINER functions; authenticated users can execute 45 such functions. Each exposed function must enforce its own shop and permission checks.
- Supabase reported 45 authenticated-executable SECURITY DEFINER function warnings.
- Supabase reported 12 multiple-permissive-policy performance warnings and 39 unindexed foreign-key findings.
- Leaked-password protection is disabled in Auth.
- No critical advisor findings were reported.
- These warnings are not proof of exploitability by themselves; review function bodies and effective permissions before changing grants.

## Next implementation sequence
1. Lock Staging to TEST-only and make environment identity explicit.
2. Correct the canonical 03:00 business-date function and align closing/report queries.
3. Repair Custom Cocktail ledger writes and add idempotency.
4. Enforce `sales_create` and other operation permissions inside SECURITY DEFINER RPCs.
5. Add reconciliation checks that compare transactions, movement ledger, stock balances, and closing snapshots.
6. Make historical report estimates visibly distinct from verified snapshots.
7. Implement and test PNG save/share on iPhone.
8. Run controlled multi-day tests with isolated test data; do not pollute existing catalog data.
9. Run regression, security, and 7-day continuity tests before any Production proposal.

## Release decision
NOT PRODUCTION READY. No Production changes are authorized or proposed by this audit.
