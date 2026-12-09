-- GLUR TEST workspace reset: keep master setup, discard test activity, restore a saved starting stock baseline.
CREATE TABLE IF NOT EXISTS public.glur_test_stock_baseline (
  shop_id uuid NOT NULL REFERENCES public.glur_shops(id) ON DELETE CASCADE,
  stock_id uuid NOT NULL REFERENCES public.glur_stock(id) ON DELETE CASCADE,
  quantity numeric NOT NULL DEFAULT 0,
  cost_per_unit numeric NOT NULL DEFAULT 0,
  captured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (shop_id, stock_id)
);
CREATE TABLE IF NOT EXISTS public.glur_test_cost_catalog_baseline (
  shop_id uuid NOT NULL REFERENCES public.glur_shops(id) ON DELETE CASCADE,
  catalog_id uuid NOT NULL REFERENCES public.glur_cost_catalog(id) ON DELETE CASCADE,
  purchase_price numeric NOT NULL DEFAULT 0,
  package_size numeric NOT NULL DEFAULT 1,
  captured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (shop_id, catalog_id)
);
ALTER TABLE public.glur_test_stock_baseline ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.glur_test_cost_catalog_baseline ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.glur_test_stock_baseline FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.glur_test_cost_catalog_baseline FROM PUBLIC, anon, authenticated;

INSERT INTO public.glur_test_stock_baseline(shop_id,stock_id,quantity,cost_per_unit)
SELECT shop_id,id,quantity,cost_per_unit FROM public.glur_stock
WHERE shop_id='e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af'
ON CONFLICT(shop_id,stock_id) DO UPDATE
SET quantity=excluded.quantity,cost_per_unit=excluded.cost_per_unit,captured_at=now();

INSERT INTO public.glur_test_cost_catalog_baseline(shop_id,catalog_id,purchase_price,package_size)
SELECT shop_id,id,purchase_price,package_size FROM public.glur_cost_catalog
WHERE shop_id='e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af'
ON CONFLICT(shop_id,catalog_id) DO UPDATE
SET purchase_price=excluded.purchase_price,package_size=excluded.package_size,captured_at=now();

CREATE OR REPLACE FUNCTION public.glur_test_save_workspace_baseline(p_shop_id uuid,p_confirmation text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_uid uuid:=auth.uid();v_stock_count bigint;v_catalog_count bigint;
BEGIN
 IF p_shop_id IS DISTINCT FROM 'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af'::uuid THEN RAISE EXCEPTION 'TEST ONLY' USING ERRCODE='42501';END IF;
 IF v_uid IS NULL OR NOT glur_private.is_developer(p_shop_id)
 OR NOT EXISTS(SELECT 1 FROM public.glur_members WHERE shop_id=p_shop_id AND user_id=v_uid AND role='owner')
 THEN RAISE EXCEPTION 'Developer owner required' USING ERRCODE='42501';END IF;
 IF p_confirmation IS DISTINCT FROM 'SAVE TEST BASELINE' THEN RAISE EXCEPTION 'Confirmation mismatch';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_shop_id::text,71290));
 DELETE FROM public.glur_test_stock_baseline WHERE shop_id=p_shop_id;
 INSERT INTO public.glur_test_stock_baseline(shop_id,stock_id,quantity,cost_per_unit)
 SELECT shop_id,id,quantity,cost_per_unit FROM public.glur_stock WHERE shop_id=p_shop_id;
 GET DIAGNOSTICS v_stock_count=ROW_COUNT;
 DELETE FROM public.glur_test_cost_catalog_baseline WHERE shop_id=p_shop_id;
 INSERT INTO public.glur_test_cost_catalog_baseline(shop_id,catalog_id,purchase_price,package_size)
 SELECT shop_id,id,purchase_price,package_size FROM public.glur_cost_catalog WHERE shop_id=p_shop_id;
 GET DIAGNOSTICS v_catalog_count=ROW_COUNT;
 RETURN jsonb_build_object('status','baseline_saved','stock_items',v_stock_count,'cost_catalog_items',v_catalog_count,'shop_id',p_shop_id);
END
$function$;

CREATE OR REPLACE FUNCTION public.glur_reset_test_workspace(p_shop_id uuid,p_confirmation text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_uid uuid:=auth.uid();v_counts jsonb:='{}'::jsonb;v_n bigint;
BEGIN
 IF p_shop_id IS DISTINCT FROM 'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af'::uuid THEN RAISE EXCEPTION 'TEST ONLY' USING ERRCODE='42501';END IF;
 IF v_uid IS NULL OR NOT glur_private.is_developer(p_shop_id)
 OR NOT EXISTS(SELECT 1 FROM public.glur_members WHERE shop_id=p_shop_id AND user_id=v_uid AND role='owner')
 THEN RAISE EXCEPTION 'Developer owner required' USING ERRCODE='42501';END IF;
 IF p_confirmation IS DISTINCT FROM 'RESET TEST WORKSPACE' THEN RAISE EXCEPTION 'Confirmation mismatch';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_shop_id::text,71290));
 LOCK TABLE public.glur_stock_movements,public.glur_stock_receipts,public.glur_sales,public.glur_daily_closings,public.glur_expenses,public.glur_prebatch_batches IN SHARE ROW EXCLUSIVE MODE;

 DELETE FROM public.glur_manual_usage_reviews WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_stock_movement_archive_markers WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_closing_cost_revisions WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_closing_delete_audit WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_test_closing_stock_snapshots WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_sale_adjustments WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_sale_ingredients WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_sale_items WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_sale_request_keys WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_idempotency_requests WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_stock_movements WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_stock_receipts WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_stock_count_requests WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_stock_waste_requests WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_cost_history WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_cost_catalog_history WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_prebatch_batch_inputs WHERE batch_id IN(SELECT id FROM public.glur_prebatch_batches WHERE shop_id=p_shop_id);
 DELETE FROM public.glur_prebatch_batches WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_archive_sale_tables WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_archive_table_moves WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_monthly_stock_snapshots WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_historical_opening_adjustments WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_daily_closings WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_sales WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_recipe_cost_versions WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_expenses WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_legacy_test_sale_movement_backup WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_legacy_test_count_request_backup WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_activity_audit WHERE shop_id=p_shop_id;
 DELETE FROM public.glur_data_reset_audit WHERE shop_id=p_shop_id;

 UPDATE public.glur_stock s SET quantity=coalesce(b.quantity,0),
 cost_per_unit=coalesce(b.cost_per_unit,s.cost_per_unit),updated_at=now()
 FROM (SELECT st.id,bs.quantity,bs.cost_per_unit FROM public.glur_stock st
 LEFT JOIN public.glur_test_stock_baseline bs ON bs.shop_id=st.shop_id AND bs.stock_id=st.id
 WHERE st.shop_id=p_shop_id) b
 WHERE s.id=b.id AND s.shop_id=p_shop_id;

 UPDATE public.glur_cost_catalog c SET purchase_price=b.purchase_price,package_size=b.package_size,updated_at=now()
 FROM public.glur_test_cost_catalog_baseline b
 WHERE b.shop_id=p_shop_id AND b.catalog_id=c.id;

 RETURN jsonb_build_object('status','test_workspace_reset','shop_id',p_shop_id,'deleted_counts',v_counts,
 'stock_restored_from_baseline',true,'recipes_preserved',true,'members_and_permissions_preserved',true,
 'test_data_backup_created',false,'test_history_retained',false);
END
$function$;

REVOKE ALL ON FUNCTION public.glur_test_save_workspace_baseline(uuid,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.glur_reset_test_workspace(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.glur_test_save_workspace_baseline(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.glur_reset_test_workspace(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.glur_reset_test_transactions(uuid,text,text) FROM PUBLIC,anon,authenticated;
