# GLUR.BAR Unified Environment Architecture — 2026-12-10

## Decision

GLUR.BAR now uses one Supabase project for authentication and data access, with TEST and LIVE isolated as two shop scopes inside the same database.

- Shared Supabase project: `zkicghxgfuybwfnwxlfg` (Glur-Bar)
- Shared Auth session: one project-specific browser storage key
- Primary developer identity: `owner002`
- TEST shop scope: `e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af`
- LIVE shop scope: `bdd83213-8d38-42d7-bd35-835506dc25ac`

The old TEST Supabase project (`kjgbhvdisgroxoypqytm`) is retained as a legacy reference/backup and is no longer intended to be used by the unified frontend. It has not been deleted or paused.

## User experience

1. Sign in once as `owner002` using the LIVE Supabase Auth identity.
2. Switch TEST/LIVE from the environment selector.
3. The same authenticated session is reused; only the active `shop_id` changes.
4. TEST data and LIVE business data remain separate through shop membership and RLS/RPC checks.
5. TEST is for experimentation. Only reviewed application code and reviewed database migrations should be promoted to LIVE. TEST rows must never be copied into LIVE as part of a code release.

## Database baseline applied

Before changing the TEST shop scope, a full table snapshot was created in schema:

`glur_unified_backup_20261210`

The backup manifest confirms 46 GLUR tables were copied. The snapshot includes the old TEST shop scope's 34 sales, 121 stock movements, 3 receipts, and 7 daily closings.

The LIVE project's TEST shop scope was reset and rebuilt from the current LIVE master catalogue using new row IDs, preserving shop membership and permissions. The LIVE shop scope was not modified by this reset.

Verified TEST baseline after reset:

- 66 stock items, all quantities zero
- 58 cocktail recipes
- 120 recipe ingredient rows
- 66 non-stock recipe ingredient rows
- 18 cost catalogue rows
- 0 sales, stock movements, receipts, daily closings, and expenses
- `owner002` is a member of the TEST shop and is present in the global developer registry

The TEST and LIVE master catalogue comparison returned zero differences for stock definitions, recipe definitions, stock-based recipe ingredients, non-stock ingredients, and cost catalogue values. Stock and recipe primary keys are distinct between the two shop scopes.

## Frontend changes in this release branch

- Both environment modes now use the LIVE Supabase project URL and publishable key.
- The selected environment changes only the active shop scope.
- Both modes use the same Supabase Auth storage key and persistent session.
- The login screen accepts the developer username `owner002`; first-owner signup is hidden in both modes.
- TEST labels now describe a separate data scope rather than a separate database.
- Permission refresh failures retain the last known permission snapshot instead of temporarily clearing it and forcing navigation to the dashboard.
- Navigation state is saved to both session and local storage with guarded access, and Safari back-forward cache restoration triggers a session/permission recheck.

## Release safety rules

- Never point TEST and LIVE at the same `shop_id`.
- Never promote TEST transaction rows into LIVE.
- Promote reviewed code and SQL migrations only.
- Database migrations must be additive or explicitly reviewed, transactional where possible, and tested against TEST before LIVE.
- Keep the legacy TEST project and the unified backup schema until the new flow has passed physical iPhone validation and a successful production operating cycle.
- Do not describe the app as fully production-ready until authenticated browser/iPhone E2E, operational regression, report sharing, and security review are complete.

## Known release gates

The current LIVE Supabase security checks still report warnings requiring review:
- 60 authenticated-executable `SECURITY DEFINER` functions. These require function-by-function authorization review; do not blanket-revoke them because some are intentional RPC entry points.
- Leaked-password protection is disabled in Supabase Auth and must be enabled in project Auth settings.
- Performance advisories remain for RLS initialization plans and multiple permissive policies.

Physical iPhone testing is also required for:
- one-login behavior across TEST/LIVE
- session persistence after Safari tab switching and refresh
- TEST/LIVE data isolation
- sale/receipt/closing workflows
- PNG report share/save to LINE and Photos

