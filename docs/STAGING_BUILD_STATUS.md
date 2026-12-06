# GLUR.BAR Staging Build Status

Last verified: 2026-12-06

## Completed
- Applied migration `20261206105723_glur_core_inventory_sales_schema` to Supabase Staging project `kjgbhvdisgroxoypqytm`.
- Created 13 core tables: members, stock, recipes, recipe ingredients, nonstock recipe ingredients, stock cost history, cost catalog, cost catalog history, stock receipts, stock movements, sales, sale ingredients, and sale adjustments.
- Verified all 13 tables have Row Level Security enabled.
- Verified the migration is recorded in Supabase migration history.
- Verified zero rows in core business tables after installation.
- Production project remains paused and untouched.

## Current blocker
Staging currently has zero Supabase Auth users and zero shop memberships. The application cannot be safely tested as an authenticated shop user until a staging login and owner membership are provisioned. Do not seed a guessed user ID or expose a public owner-bootstrap RPC.

## Not yet complete
The schema is only the data foundation. The following are not yet installed/verified:
- Atomic receiving RPC that updates stock, records receipt, movement, and cost history together.
- Atomic priced-sale RPC with idempotency key, recipe validation, cost snapshot, stock locks, and ingredient deduction.
- Staff/manager role matrix aligned with existing frontend permissions.
- Daily/monthly sales, cost, and gross-profit reporting.
- Frontend environment switch from paused Production URL to Staging URL for controlled testing.
- End-to-end authenticated tests.

## Safety
- No production restore, reset, or writes.
- No historical sales/stock data imported.
- No paid plan or resources enabled.
- Do not use the new Staging schema for live operations until auth, RPCs, and end-to-end tests are complete.
