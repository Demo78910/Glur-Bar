# GLUR.BAR — Zero-Cost Inventory & Sales Rebuild Plan

## Decision

Rebuild the inventory, sales ledger, and management reporting foundation first. Do not expand into a full POS workflow in this phase.

**Hard constraint:** incremental cost must remain THB 0. Do not upgrade Supabase, enable paid add-ons/PITR, create Supabase database branches, add paid services, or perform any action that may incur a charge. If a platform action presents a cost-confirmation prompt, stop and report it.

## Environment facts verified on 2026-12-06

- GitHub repository: `Demo78910/Glur-Bar`.
- Supabase organization is on the Free plan (verified in the project audit).
- Production project `Glur-Bar` (`zkicghxgfuybwfnwxlfg`) was previously observed as `INACTIVE`; do not restore it without a verified free recovery path and a cost check.
- Staging project `GLUR-BAR-STAGING` (`kjgbhvdisgroxoypqytm`) is `ACTIVE_HEALTHY`.
- Staging currently has zero tables in `public` and `private`, and zero migration records.
- No database writes, restores, resets, or schema changes have been made as part of this audit.

## Product scope — phase 1

### Build first

1. Ingredient / product master data.
2. Categories and subcategories.
3. Brands and product variants (e.g. multiple gin brands remain distinct).
4. Units and unit conversions (ml, bottle, g, kg, etc.).
5. Supplier directory.
6. Recipe master and recipe ingredient links.
7. Opening stock / receiving / adjustments / waste / stock balance.
8. Sales records and sales line items (not a full POS terminal).
9. Daily and monthly sales summaries.
10. Stock valuation, ingredient usage, theoretical-vs-actual reconciliation, and gross-profit reporting.

### Explicitly defer

- Full POS terminal, cashier workflow, payment gateway, printer integration, table management, and advanced order orchestration.
- Paid analytics, paid backups, paid automation, and any new paid service.

## Reset policy — preserve master data, reset transactions

The intended reset is a **transaction reset**, never a schema wipe.

### Preserve

- Existing ingredient/product IDs and names.
- Categories, subcategories, brands, SKU/barcodes.
- Units, conversion factors, and stock-tracking settings.
- Supplier master data.
- Cocktail recipes, recipe ingredients, non-stock recipe ingredients.
- Pre-batch recipes and their definitions.
- Recipe cost history/version records where available and useful.
- Shop identity, membership/authorization configuration, and required audit structures.

Preserve primary keys and foreign-key relationships. Do not delete and recreate master rows merely to make balances zero.

### Reset only after a verified source backup/export and an approved table-by-table dependency plan

- Historical sales headers and line items.
- Historical sale ingredient-consumption rows and sale adjustments.
- Historical receiving/stock movement/stock count/waste transactions.
- Historical daily closing and reporting snapshots.
- Historical expenses and operational adjustments if the owner confirms they are part of the new accounting period.

Do not truncate tables by wildcard, schema, or guessed table names. Do not remove audit/security records indiscriminately. Record the reset event in a durable audit record.

### Opening state after reset

- Every tracked ingredient retains its master record but has an opening quantity of zero.
- Sales start from the chosen new start date with no legacy sales included in new-period totals.
- New receipts create the first stock quantities and establish current purchase cost.
- Recipes remain selectable and connected to the same ingredient IDs.
- Recipe costing must clearly distinguish a saved/last-known cost from a current cost based on new purchasing data. Missing current purchase costs must not silently become zero-cost ingredients.

## Architecture and implementation sequence

### Phase A — inventory the source of truth

- Recover a legitimate schema baseline and recipe/master-data export from a verified free source: existing Git history, repository SQL, an accessible production backup, or a user-provided export.
- Compare every app-referenced table and RPC against the recovered schema.
- Build a dependency map before writing DDL or reset SQL.
- If no free source contains the original master data, stop and ask the owner before reconstructing it. Never claim that the original recipes have been preserved when they have not been recovered.

### Phase B — establish a reproducible schema

- Create ordered, reviewed SQL migration files in the repository from the recovered baseline.
- Include primary keys, foreign keys, constraints, indexes, timestamps, and shop scoping.
- Enable RLS on every exposed table and implement policies based on the actual shop/member authorization model.
- Keep privileged functions narrowly scoped and explicitly check authorization.
- Keep secrets out of frontend code.
- Do not apply migrations to Production in this phase.

### Phase C — validate staging

- Apply only reviewed migrations to the existing free Staging project after the schema is complete.
- Validate master-data integrity, recipe links, unit conversion, receiving, stock movements, stock balance, sale recording, ingredient consumption, and reporting.
- Use deterministic test fixtures and verify that reset operations preserve master-data IDs.
- Run Supabase security/performance/health checks after schema changes.

### Phase D — build the user experience

- Keep the existing app's visual identity where practical.
- Prioritize clear pages for Master Data, Stock, Receiving, Stock Movement, Sales, and Reports.
- Sales entry can be a lightweight transaction-entry flow; do not build a full POS terminal yet.
- Make empty states useful: zero stock and zero sales are valid starting states, not errors.

### Phase E — production gate

Production remains untouched until all of the following are true:
- A free, verified backup/export of the original data exists and has been checked for recipes and master data.
- The exact reset table list and foreign-key order have been reviewed.
- Staging tests pass.
- The Production restore/reset path is confirmed to cost THB 0.
- The owner explicitly approves the final production operation.

## Acceptance criteria

- No new subscription, paid add-on, paid database branch, or unexpected charge.
- Master data and recipe relationships remain intact through reset.
- Stock quantities start at zero without deleting ingredient identities.
- Sales and reports start a clean new period.
- Receiving increases stock and updates purchase-cost history correctly.
- Sales consume recipe ingredients using the existing recipe definitions.
- Reports reconcile sales, ingredient usage, stock movement, and costs.
- No production restore, destructive reset, or production migration occurs before the production gate is satisfied.
