# GLUR.BAR — Frontend Database Contract Inventory

Generated from `index.html` on branch `development/inventory-sales-foundation`.

## Environment check
- Staging project `kjgbhvdisgroxoypqytm` is `ACTIVE_HEALTHY`.
- Staging has no tables in `public` or `private`, and no migration records.
- The frontend currently targets the paused Production URL `https://zkicghxgfuybwfnwxlfg.supabase.co`.
- No database writes were performed during this inventory.

## Tables referenced by the frontend

### Identity and authorization
- `glur_members`
- `glur_usernames`
- `glur_activity_audit`

### Master data and recipes
- `glur_stock`
- `glur_recipes`
- `glur_recipe_ingredients`
- `glur_recipe_nonstock_ingredients`
- `glur_prebatch_recipes`
- `glur_prebatch_ingredients`
- `glur_prebatch_nonstock_ingredients`

### Costing
- `glur_cost_history`
- `glur_cost_catalog`
- `glur_cost_catalog_history`

### Inventory transactions
- `glur_stock_receipts`
- `glur_stock_movements`
- `glur_stock_count_requests`
- `glur_stock_waste_requests`
- `glur_prebatch_batches`
- `glur_prebatch_batch_inputs`

### Sales and finance
- `glur_sales`
- `glur_sale_items`
- `glur_sale_ingredients`
- `glur_sale_adjustments`
- `glur_expenses`
- `glur_daily_closings`
- `glur_historical_opening_adjustments`

### Reset and test support
- `glur_data_reset_audit`
- `glur_test_closing_stock_snapshots`

Total: 28 table names.

## RPCs referenced by the frontend

```text
glur_adjust_sale_ingredient
glur_cancel_expense
glur_capture_monthly_stock
glur_close_business_day
glur_daily_stock_reconciliation
glur_delete_prebatch_recipe
glur_delete_unused_recipe
glur_employee_profile_set
glur_employee_profiles_list
glur_get_member_permissions
glur_import_live_recipe
glur_import_test_recipe
glur_is_developer
glur_list_staged_historical_sales
glur_manual_consumption
glur_monthly_report
glur_monthly_stock_summary
glur_my_employee_identity
glur_my_permissions
glur_owner002_receive_stock_on_date
glur_owner002_set_receipt_date
glur_owner_clone_live_to_test
glur_owner_clone_preview
glur_owner_delete_daily_closing
glur_owner_reset_data
glur_owner_stock_archive
glur_owner_stock_inspect
glur_post_staged_historical_sale
glur_profit_report
glur_read_monthly_stock
glur_receive_stock_on_business_date
glur_receive_stock_v2
glur_reconcile_daily_closing
glur_record_backdated_sale
glur_record_custom_cocktail_v2
glur_record_sale_priced
glur_reset_test_transactions
glur_review_manual_consumption
glur_review_stock_count
glur_review_stock_waste
glur_save_prebatch_recipe
glur_save_recipe_cost_version
glur_set_member_permissions
glur_set_prebatch_standard_yield
glur_set_recipe_active
glur_stock_actor_names
glur_submit_stock_count
glur_submit_stock_waste
glur_update_prebatch_recipe
glur_usage_review_history
glur_usage_review_list
```

Total: 51 RPC names.

## Build decision
The frontend contract is known, but the original baseline DDL is not present in the inspected repository tree. The SQL files currently available are incremental patches that assume existing tables/functions. Therefore:
1. Do not apply these patches to empty Staging in arbitrary order.
2. Reconstruct only the required first-phase schema: shop membership/authorization, ingredient stock master, recipe master and links, cost catalog/history, receiving/stock movements, sales and sale ingredient usage, and reporting views/functions.
3. Defer employee-profile, historical-import, developer-only, archive, and full reset RPCs unless the current first-phase UI needs them.
4. Keep every table shop-scoped and RLS-protected; authorization must be verified from the actual membership model before implementation.
5. Add integration tests before applying migrations to Staging.

## First-phase scope
- Ingredient/product master and units
- Recipe master and recipe ingredients
- Current purchase cost and cost history
- Receiving and stock movements
- Lightweight sales entry and recipe ingredient consumption
- Daily/monthly sales, stock, cost, and gross-profit reports

No POS terminal, payment integration, printing, or historical transaction migration in this phase.
