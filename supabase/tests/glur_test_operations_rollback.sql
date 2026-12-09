-- Rollback-only GLUR TEST operations regression probe.
-- Run only against GLUR-BAR-STAGING. All temporary receipt, sale, ledger,
-- report and closing-side effects are rolled back before this script returns.
DO $glur_test$
DECLARE
  v_shop uuid := 'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af';
  v_user uuid;
  v_day date := ((now() AT TIME ZONE 'Asia/Bangkok') - interval '3 hours')::date;
  v_recipe uuid;
  v_stock uuid;
  v_price numeric;
  v_need numeric;
  v_cost numeric;
  v_initial numeric;
  v_receipt_qty numeric;
  v_receipt_cost numeric;
  v_receipt_key uuid := gen_random_uuid();
  v_sale_key uuid := gen_random_uuid();
  v_custom_key uuid := gen_random_uuid();
  v_receipt_id uuid;
  v_receipt_retry uuid;
  v_batch_first jsonb;
  v_batch_retry jsonb;
  v_sale_id uuid;
  v_sale_retry uuid;
  v_custom_id uuid;
  v_custom_retry uuid;
  v_report_before jsonb;
  v_report_after jsonb;
  v_revenue_before numeric;
  v_revenue_after numeric;
  v_transactions_before integer;
  v_transactions_after integer;
  v_opening_before numeric;
  v_opening_after numeric;
  v_used_before numeric;
  v_used_after numeric;
  v_received_before numeric;
  v_received_after numeric;
  v_sales_before integer;
  v_sales_after integer;
  v_items_before integer;
  v_items_after integer;
  v_ingredients_before integer;
  v_ingredients_after integer;
  v_movements_before integer;
  v_movements_after integer;
  v_receipts_before integer;
  v_receipts_after integer;
  v_idem_before integer;
  v_idem_after integer;
  v_mismatch_rejected boolean := false;
  v_probe_ok boolean := false;
BEGIN
  SELECT user_id INTO v_user
  FROM public.glur_members
  WHERE shop_id=v_shop AND role='owner'
  ORDER BY created_at
  LIMIT 1;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'TEST Owner membership is required for this probe';
  END IF;

  SELECT r.id, COALESCE(r.selling_price,0), x.stock_id, x.quantity,
         s.quantity, s.cost_per_unit
  INTO v_recipe,v_price,v_stock,v_need,v_initial,v_cost
  FROM public.glur_recipes r
  JOIN LATERAL (
    SELECT stock_id,quantity
    FROM public.glur_recipe_ingredients
    WHERE shop_id=r.shop_id AND recipe_id=r.id
    ORDER BY stock_id
    LIMIT 1
  ) x ON true
  JOIN public.glur_stock s
    ON s.shop_id=r.shop_id AND s.id=x.stock_id AND s.is_active
  WHERE r.shop_id=v_shop
    AND r.is_active
    AND x.quantity>0
    AND (SELECT count(*) FROM public.glur_recipe_ingredients i
         WHERE i.shop_id=r.shop_id AND i.recipe_id=r.id)=1
  ORDER BY r.name
  LIMIT 1;

  IF v_recipe IS NULL OR v_stock IS NULL OR v_need IS NULL THEN
    RAISE EXCEPTION 'No active one-stock-ingredient recipe is available in TEST';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);

  BEGIN
    v_report_before := public.glur_profit_report(v_shop,v_day,v_day);
    v_revenue_before := COALESCE((v_report_before#>>'{summary,revenue}')::numeric,0);
    v_transactions_before := COALESCE((v_report_before#>>'{summary,transactions}')::integer,0);

    SELECT opening_quantity,used_quantity,received_quantity
    INTO v_opening_before,v_used_before,v_received_before
    FROM public.glur_daily_stock_reconciliation(v_shop,v_day,v_day)
    WHERE stock_id=v_stock;

    SELECT count(*) INTO v_sales_before FROM public.glur_sales WHERE shop_id=v_shop;
    SELECT count(*) INTO v_items_before FROM public.glur_sale_items WHERE shop_id=v_shop;
    SELECT count(*) INTO v_ingredients_before FROM public.glur_sale_ingredients WHERE shop_id=v_shop;
    SELECT count(*) INTO v_movements_before FROM public.glur_stock_movements WHERE shop_id=v_shop;
    SELECT count(*) INTO v_receipts_before FROM public.glur_stock_receipts WHERE shop_id=v_shop;
    SELECT count(*) INTO v_idem_before FROM public.glur_idempotency_requests WHERE shop_id=v_shop;

    -- Receive enough stock for two one-glass sales; retry must not add stock twice.
    v_receipt_qty := GREATEST((v_need*3)-v_initial,v_need*3);
    v_receipt_cost := v_receipt_qty*GREATEST(COALESCE(v_cost,0),0);
    v_receipt_id := public.glur_receive_stock_v2(
      v_shop,v_stock,v_receipt_qty,v_receipt_cost,'purchase',
      'GLUR QA ROLLBACK','Automated regression probe','average',v_receipt_key
    );
    v_receipt_retry := public.glur_receive_stock_v2(
      v_shop,v_stock,v_receipt_qty,v_receipt_cost,'purchase',
      'GLUR QA ROLLBACK','Automated regression probe','average',v_receipt_key
    );
    IF v_receipt_id IS DISTINCT FROM v_receipt_retry THEN
      RAISE EXCEPTION 'Receipt idempotency failed';
    END IF;

    -- Quick Sale multi-menu batch retry must return the original sale ID.
    v_batch_first := public.glur_record_sales_batch(v_shop,jsonb_build_array(jsonb_build_object(
      'recipe_id',v_recipe,'quantity',1,'note','GLUR QA ROLLBACK',
      'request_key',v_sale_key,'mode','normal','unit_price',v_price
    )));
    v_batch_retry := public.glur_record_sales_batch(v_shop,jsonb_build_array(jsonb_build_object(
      'recipe_id',v_recipe,'quantity',1,'note','GLUR QA ROLLBACK',
      'request_key',v_sale_key,'mode','normal','unit_price',v_price
    )));
    v_sale_id := (v_batch_first->0->>'sale_id')::uuid;
    v_sale_retry := (v_batch_retry->0->>'sale_id')::uuid;
    IF v_sale_id IS NULL OR v_sale_id IS DISTINCT FROM v_sale_retry THEN
      RAISE EXCEPTION 'Quick Sale idempotency failed';
    END IF;

    -- Custom Cocktail must be idempotent and reject a changed payload for the same key.
    v_custom_id := public.glur_record_custom_cocktail_v2(
      v_shop,'GLUR QA CUSTOM ROLLBACK',1,1,
      jsonb_build_array(jsonb_build_object('stock_id',v_stock,'quantity',v_need)),
      '[]'::jsonb,'GLUR QA ROLLBACK',v_custom_key
    );
    v_custom_retry := public.glur_record_custom_cocktail_v2(
      v_shop,'GLUR QA CUSTOM ROLLBACK',1,1,
      jsonb_build_array(jsonb_build_object('stock_id',v_stock,'quantity',v_need)),
      '[]'::jsonb,'GLUR QA ROLLBACK',v_custom_key
    );
    IF v_custom_id IS NULL OR v_custom_id IS DISTINCT FROM v_custom_retry THEN
      RAISE EXCEPTION 'Custom Cocktail idempotency failed';
    END IF;

    BEGIN
      PERFORM public.glur_record_custom_cocktail_v2(
        v_shop,'GLUR QA CUSTOM ROLLBACK',1,2,
        jsonb_build_array(jsonb_build_object('stock_id',v_stock,'quantity',v_need)),
        '[]'::jsonb,'GLUR QA ROLLBACK',v_custom_key
      );
      RAISE EXCEPTION 'Expected changed-payload request-key rejection';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM='Request key was already used for a different payload' THEN
        v_mismatch_rejected := true;
      ELSIF SQLERRM<>'Expected changed-payload request-key rejection' THEN
        RAISE;
      END IF;
    END;
    IF NOT v_mismatch_rejected THEN RAISE EXCEPTION 'Changed-payload reuse was not rejected'; END IF;

    -- Reconcile all affected business totals and ledger counts.
    v_report_after := public.glur_profit_report(v_shop,v_day,v_day);
    v_revenue_after := COALESCE((v_report_after#>>'{summary,revenue}')::numeric,0);
    v_transactions_after := COALESCE((v_report_after#>>'{summary,transactions}')::integer,0);

    SELECT opening_quantity,used_quantity,received_quantity
    INTO v_opening_after,v_used_after,v_received_after
    FROM public.glur_daily_stock_reconciliation(v_shop,v_day,v_day)
    WHERE stock_id=v_stock;

    SELECT count(*) INTO v_sales_after FROM public.glur_sales WHERE shop_id=v_shop;
    SELECT count(*) INTO v_items_after FROM public.glur_sale_items WHERE shop_id=v_shop;
    SELECT count(*) INTO v_ingredients_after FROM public.glur_sale_ingredients WHERE shop_id=v_shop;
    SELECT count(*) INTO v_movements_after FROM public.glur_stock_movements WHERE shop_id=v_shop;
    SELECT count(*) INTO v_receipts_after FROM public.glur_stock_receipts WHERE shop_id=v_shop;
    SELECT count(*) INTO v_idem_after FROM public.glur_idempotency_requests WHERE shop_id=v_shop;

    IF v_revenue_after-v_revenue_before <> v_price+1
       OR v_transactions_after-v_transactions_before <> 2 THEN
      RAISE EXCEPTION 'Profit report delta mismatch';
    END IF;
    IF v_opening_after IS DISTINCT FROM v_opening_before
       OR v_used_after-v_used_before <> v_need*2
       OR v_received_after-v_received_before <> v_receipt_qty THEN
      RAISE EXCEPTION 'Daily stock reconciliation delta mismatch';
    END IF;
    IF v_sales_after-v_sales_before <> 2
       OR v_items_after-v_items_before <> 2
       OR v_ingredients_after-v_ingredients_before <> 2
       OR v_movements_after-v_movements_before <> 3
       OR v_receipts_after-v_receipts_before <> 1
       OR v_idem_after-v_idem_before <> 1 THEN
      RAISE EXCEPTION 'Transaction ledger count mismatch';
    END IF;

    RAISE EXCEPTION 'GLUR_TEST_ROLLBACK_PROBE';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='GLUR_TEST_ROLLBACK_PROBE' THEN
      v_probe_ok := true;
    ELSE
      RAISE;
    END IF;
  END;

  IF NOT v_probe_ok THEN RAISE EXCEPTION 'Regression probe did not complete'; END IF;
END
$glur_test$;