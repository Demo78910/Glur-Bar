# GLUR.BAR Staging Rebuild Audit
Date: 2026-12-06
Repository: Demo78910/Glur-Bar
Branch: development/inventory-sales-foundation

## Executive result

- Supabase account integration is connected.
- GLUR-BAR-STAGING (kjgbhvdisgroxoypqytm) is ACTIVE_HEALTHY, PostgreSQL 17.11.
- A direct read-only SQL probe succeeded as database role postgres.
- The public schema contains zero business tables and the Supabase migration list is empty.
- Glur-Bar (zkicghxgfuybwfnwxlfg) is INACTIVE; its database was not inspected or changed.
- No reset, DDL, DML, restore, or production operation was performed.

## Application contract recovered from main/index.html

The checked-in frontend currently targets the inactive production project:
https://zkicghxgfuybwfnwxlfg.supabase.co

Tenant/shop identifiers embedded in the app:
- LIVE: bdd83213-8d38-42d7-bd35-835506dc25ac
- TEST: e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af

The frontend references these public tables:
- glur_activity_audit
- glur_cost_catalog
- glur_cost_catalog_history
- glur_cost_history
- glur_daily_closings
- glur_data_reset_audit
- glur_expenses
- glur_historical_opening_adjustments
- glur_members
- glur_prebatch_batch_inputs
- glur_prebatch_batches
- glur_prebatch_ingredients
- glur_prebatch_nonstock_ingredients
- glur_prebatch_recipes
- glur_recipe_ingredients
- glur_recipe_nonstock_ingredients
- glur_recipes
- glur_sale_adjustments
- glur_sale_ingredients
- glur_sale_items
- glur_sales
- glur_stock
- glur_stock_count_requests
- glur_stock_movements
- glur_stock_receipts
- glur_stock_waste_requests
- glur_test_closing_stock_snapshots
- glur_usernames

RPC references include:
- glur_record_sale_priced
- glur_record_custom_cocktail_v2
- glur_record_backdated_sale
- glur_receive_stock_v2
- glur_manual_consumption
- glur_submit_stock_count / glur_review_stock_count
- glur_submit_stock_waste / glur_review_stock_waste
- glur_monthly_report / glur_profit_report
- glur_daily_stock_reconciliation / glur_close_business_day
- glur_save_recipe_cost_version
- glur_import_test_recipe / glur_import_live_recipe
- glur_owner_clone_live_to_test / glur_owner_reset_data

## Existing SQL files reviewed

Repository SQL files include incremental changes for recipe cost versions, recipe import, backdated sales, supplier gift receiving, pre-batch standard yield and costing, non-stock ingredient costing, developer access, and test-only operations.

These scripts are NOT a complete initial schema. They reference prerequisite objects such as glur_shops, glur_recipes, glur_stock, glur_sales, glur_stock_allowed, and private authorization functions. Applying them to empty STAGING as-is is unsafe and will fail or create an incomplete system.

## Recipe preservation status

- No recipe rows were found in STAGING because there are no business tables there.
- Recipe count and completeness in inactive PRODUCTION are unknown.
- The repository contains application logic and recipe schema extensions, but no complete recipe data export or base-schema dump was found in the current repository tree.
- No claim is made that recipes have been backed up.

## Safe next steps

1. Obtain a verified backup/export of inactive PRODUCTION before restoration or migration.
2. Restore/inspect the inactive production project only after confirming billing/compute implications with the owner.
3. Export and validate all cocktail and pre-batch recipes, ingredient rows, metadata, and image references.
4. Recover or reconstruct exact base DDL and migration history from a verified source.
5. Build the baseline on STAGING in reviewed, versioned migrations.
6. Test recipe import and operational flows before any production change.

## Explicit prohibitions

- Do not run reset_test_transactions_REVIEW_BEFORE_APPLY.sql as a schema bootstrap.
- Do not run incremental SQL extensions until prerequisite tables, functions, policies, and triggers are present.
- Do not change the frontend Supabase URL to STAGING until staging schema, auth, storage, and edge functions are ready.
- Do not reset, delete, truncate, or overwrite production data.
