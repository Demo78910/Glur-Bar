-- GLUR.BAR security hardening deployed to GLUR-BAR-STAGING on 2026-12-06.
-- These RPCs are authenticated staff/manager workflows and must not be callable by anon.
revoke all on function public.glur_cancel_expense(uuid,text) from public,anon;
grant execute on function public.glur_cancel_expense(uuid,text) to authenticated;
revoke all on function public.glur_delete_prebatch_recipe(uuid) from public,anon;
grant execute on function public.glur_delete_prebatch_recipe(uuid) to authenticated;
revoke all on function public.glur_produce_prebatch_backdated(uuid,numeric,numeric,date,text) from public,anon;
grant execute on function public.glur_produce_prebatch_backdated(uuid,numeric,numeric,date,text) to authenticated;
revoke all on function public.glur_produce_prebatch(uuid,numeric,numeric,text) from public,anon;
grant execute on function public.glur_produce_prebatch(uuid,numeric,numeric,text) to authenticated;
revoke all on function public.glur_review_stock_count(uuid,boolean,text) from public,anon;
grant execute on function public.glur_review_stock_count(uuid,boolean,text) to authenticated;
revoke all on function public.glur_review_stock_waste(uuid,boolean,text) from public,anon;
grant execute on function public.glur_review_stock_waste(uuid,boolean,text) to authenticated;
revoke all on function public.glur_save_prebatch_recipe(uuid,text,uuid,text,jsonb) from public,anon;
grant execute on function public.glur_save_prebatch_recipe(uuid,text,uuid,text,jsonb) to authenticated;
revoke all on function public.glur_set_prebatch_standard_yield(uuid,numeric) from public,anon;
grant execute on function public.glur_set_prebatch_standard_yield(uuid,numeric) to authenticated;
revoke all on function public.glur_submit_stock_count(uuid,uuid,numeric,text,text) from public,anon;
grant execute on function public.glur_submit_stock_count(uuid,uuid,numeric,text,text) to authenticated;
revoke all on function public.glur_submit_stock_waste(uuid,uuid,numeric,text,text) from public,anon;
grant execute on function public.glur_submit_stock_waste(uuid,uuid,numeric,text,text) to authenticated;
revoke all on function public.glur_update_prebatch_recipe(uuid,text,uuid,text,jsonb) from public,anon;
grant execute on function public.glur_update_prebatch_recipe(uuid,text,uuid,text,jsonb) to authenticated;

-- Keep the original unique partial index; remove the duplicate equivalent index.
drop index if exists public.glur_sales_shop_request_key_uidx;
