-- Safe rollback-only smoke test for the disposable TEST workspace reset.
-- Run only against the unified Glur-Bar Supabase project.
-- Both RPC calls are rolled back; no TEST data is actually removed.
BEGIN;
SELECT set_config(
  'request.jwt.claim.sub',
  (SELECT user_id::text FROM public.glur_usernames WHERE username='owner002'),
  true
);
SELECT public.glur_test_save_workspace_baseline(
  'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af',
  'SAVE TEST BASELINE'
) AS baseline_rpc_smoke_test;
SELECT public.glur_reset_test_workspace(
  'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af',
  'RESET TEST WORKSPACE'
) AS reset_rpc_smoke_test;
ROLLBACK;
