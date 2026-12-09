
-- GLUR.BAR integrity hardening (Staging only)
-- 1) Use the same Asia/Bangkok 03:00 business-day boundary as monthly reporting.
-- 2) Enforce sales_create in the database, not only in the frontend.
-- 3) Record custom-cocktail ingredient deductions in the stock movement ledger.

CREATE OR REPLACE FUNCTION public.glur_close_business_day(
  p_shop_id uuid,
  p_business_date date,
  p_note text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_session integer;
  v_start timestamptz;
  v_end timestamptz := now();
  v_id uuid;
  v_revenue numeric := 0;
  v_cogs numeric := 0;
  v_expenses numeric := 0;
  v_drinks numeric := 0;
  v_sales integer := 0;
  v_expense_count integer := 0;
BEGIN
  IF v_uid IS NULL OR NOT public.glur_is_shop_manager(p_shop_id) THEN
    RAISE EXCEPTION 'Manager permission required';
  END IF;

  IF p_business_date IS NULL
     OR p_business_date > (now() AT TIME ZONE 'Asia/Bangkok')::date THEN
    RAISE EXCEPTION 'Invalid business date';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_shop_id::text || ':' || p_business_date::text || ':closing', 0)
  );

  SELECT
    COALESCE(MAX(session_no), 0) + 1,
    COALESCE(
      MAX(period_end),
      ((p_business_date::timestamp + interval '3 hours') AT TIME ZONE 'Asia/Bangkok')
    )
  INTO v_session, v_start
  FROM public.glur_daily_closings
  WHERE shop_id = p_shop_id
    AND business_date = p_business_date;

  SELECT
    COALESCE(SUM(total_amount), 0),
    COALESCE(SUM(total_cost), 0),
    COALESCE(SUM(quantity_sold), 0),
    COUNT(*)
  INTO v_revenue, v_cogs, v_drinks, v_sales
  FROM public.glur_sales
  WHERE shop_id = p_shop_id
    AND COALESCE(
      backdated_business_date,
      ((sold_at AT TIME ZONE 'Asia/Bangkok') - interval '3 hours')::date
    ) = p_business_date
    AND sold_at >= v_start
    AND sold_at <= v_end;

  SELECT COALESCE(SUM(amount), 0), COUNT(*)
  INTO v_expenses, v_expense_count
  FROM public.glur_expenses
  WHERE shop_id = p_shop_id
    AND expense_date = p_business_date
    AND cancelled_at IS NULL
    AND created_at >= v_start
    AND created_at <= v_end;

  INSERT INTO public.glur_daily_closings(
    shop_id, business_date, session_no, period_start, period_end,
    revenue, cogs, gross_profit, expenses, profit_after_expenses,
    drinks_sold, sale_transactions, expense_transactions, note,
    closed_by, original_cogs
  )
  VALUES (
    p_shop_id, p_business_date, v_session, v_start, v_end,
    v_revenue, v_cogs, v_revenue - v_cogs, v_expenses,
    v_revenue - v_cogs - v_expenses, v_drinks, v_sales,
    v_expense_count, p_note, v_uid, v_cogs
  )
  RETURNING id INTO v_id;

  INSERT INTO public.glur_test_closing_stock_snapshots(
    shop_id, closing_id, stock_id, stock_name, unit, quantity, cost_per_unit
  )
  SELECT p_shop_id, v_id, id, name, unit, quantity, cost_per_unit
  FROM public.glur_stock
  WHERE shop_id = p_shop_id
    AND is_active;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.glur_record_sale_priced(
  p_shop_id uuid,
  p_recipe_id uuid,
  p_quantity integer,
  p_note text,
  p_request_key uuid,
  p_mode text,
  p_unit_price numeric
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_sale_id uuid;
  v_name text;
  v_cost numeric := 0;
  v_item record;
  v_before numeric;
  v_unit_cost numeric;
  v_need numeric;
  v_nonstock jsonb := '[]'::jsonb;
  v_consumed jsonb := '[]'::jsonb;
  v_row jsonb;
BEGIN
  IF v_uid IS NULL OR NOT public.glur_stock_allowed(p_shop_id, 'sales_create') THEN
    RAISE EXCEPTION 'Sales permission required';
  END IF;

  IF p_quantity IS NULL OR p_quantity <= 0
     OR p_unit_price IS NULL OR p_unit_price < 0
     OR p_request_key IS NULL THEN
    RAISE EXCEPTION 'Invalid sale input';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_shop_id::text || ':' || p_request_key::text, 0)
  );

  SELECT id INTO v_sale_id
  FROM public.glur_sales
  WHERE shop_id = p_shop_id
    AND request_key = p_request_key;

  IF v_sale_id IS NOT NULL THEN
    RETURN v_sale_id;
  END IF;

  SELECT name INTO v_name
  FROM public.glur_recipes
  WHERE shop_id = p_shop_id
    AND id = p_recipe_id
    AND is_active;

  IF v_name IS NULL THEN
    RAISE EXCEPTION 'Recipe not found or inactive';
  END IF;

  FOR v_item IN
    SELECT ri.stock_id, SUM(ri.quantity) AS qty, s.name AS stock_name
    FROM public.glur_recipe_ingredients ri
    JOIN public.glur_stock s
      ON s.shop_id = ri.shop_id
     AND s.id = ri.stock_id
    WHERE ri.shop_id = p_shop_id
      AND ri.recipe_id = p_recipe_id
    GROUP BY ri.stock_id, s.name
    ORDER BY ri.stock_id
  LOOP
    v_need := v_item.qty * p_quantity;

    SELECT quantity, cost_per_unit
    INTO v_before, v_unit_cost
    FROM public.glur_stock
    WHERE shop_id = p_shop_id
      AND id = v_item.stock_id
    FOR UPDATE;

    IF v_before IS NULL OR v_before < v_need THEN
      RAISE EXCEPTION 'Insufficient stock: %', v_item.stock_name;
    END IF;

    UPDATE public.glur_stock
    SET quantity = quantity - v_need,
        updated_at = now()
    WHERE shop_id = p_shop_id
      AND id = v_item.stock_id;

    INSERT INTO public.glur_stock_movements(
      shop_id, stock_id, movement_type, quantity_before, quantity_change,
      quantity_after, cost_per_unit_snapshot, reason, created_by
    )
    VALUES (
      p_shop_id, v_item.stock_id, 'sale', v_before, -v_need,
      v_before - v_need, v_unit_cost, 'Sale: ' || v_name, v_uid
    );

    v_consumed := v_consumed || jsonb_build_array(jsonb_build_object(
      'stock_id', v_item.stock_id,
      'quantity', v_need,
      'cost_per_unit', v_unit_cost
    ));

    v_cost := v_cost + (v_need * v_unit_cost);
  END LOOP;

  SELECT
    COALESCE(
      jsonb_agg(jsonb_build_object(
        'name', name,
        'quantity', quantity * p_quantity,
        'unit', unit,
        'cost_per_unit', COALESCE(cost_per_unit, 0)
      )),
      '[]'::jsonb
    ),
    v_cost + COALESCE(SUM(quantity * COALESCE(cost_per_unit, 0)) * p_quantity, 0)
  INTO v_nonstock, v_cost
  FROM public.glur_recipe_nonstock_ingredients
  WHERE shop_id = p_shop_id
    AND recipe_id = p_recipe_id;

  INSERT INTO public.glur_sales(
    shop_id, sold_by, recipe_id, recipe_name, quantity_sold,
    unit_price, total_amount, total_cost, note, nonstock_snapshot, request_key
  )
  VALUES (
    p_shop_id, v_uid, p_recipe_id, v_name, p_quantity,
    p_unit_price, p_unit_price * p_quantity, v_cost,
    p_note, v_nonstock, p_request_key
  )
  RETURNING id INTO v_sale_id;

  FOR v_row IN SELECT value FROM jsonb_array_elements(v_consumed)
  LOOP
    INSERT INTO public.glur_sale_ingredients(
      shop_id, sale_id, stock_id, quantity_used, cost_per_unit
    )
    VALUES (
      p_shop_id, v_sale_id,
      (v_row->>'stock_id')::uuid,
      (v_row->>'quantity')::numeric,
      (v_row->>'cost_per_unit')::numeric
    );

    UPDATE public.glur_stock_movements
    SET reference_id = v_sale_id
    WHERE shop_id = p_shop_id
      AND stock_id = (v_row->>'stock_id')::uuid
      AND created_by = v_uid
      AND reason = 'Sale: ' || v_name
      AND reference_id IS NULL
      AND created_at >= now() - interval '10 seconds';
  END LOOP;

  INSERT INTO public.glur_sale_items(
    shop_id, sale_id, recipe_id, recipe_name, quantity, unit_price
  )
  VALUES (p_shop_id, v_sale_id, p_recipe_id, v_name, p_quantity, p_unit_price);

  RETURN v_sale_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.glur_record_custom_cocktail_v2(
  p_shop_id uuid,
  p_name text,
  p_unit_price numeric,
  p_quantity integer,
  p_ingredients jsonb,
  p_nonstock jsonb,
  p_note text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_sale_id uuid;
  v_item jsonb;
  v_stock_id uuid;
  v_catalog_id uuid;
  v_qty numeric;
  v_before numeric;
  v_after numeric;
  v_cost numeric;
  v_total_cost numeric := 0;
  v_snapshot jsonb := '[]'::jsonb;
  v_consumed jsonb := '[]'::jsonb;
  v_row jsonb;
  v_name text;
  v_unit text;
  v_package numeric;
  v_price numeric;
  v_unit_cost numeric;
BEGIN
  IF v_uid IS NULL OR NOT public.glur_stock_allowed(p_shop_id, 'sales_create') THEN
    RAISE EXCEPTION 'Sales permission required';
  END IF;

  IF NULLIF(BTRIM(p_name), '') IS NULL
     OR p_unit_price IS NULL OR p_unit_price < 0
     OR p_quantity IS NULL OR p_quantity <= 0
     OR jsonb_typeof(p_ingredients) <> 'array'
     OR jsonb_typeof(COALESCE(p_nonstock, '[]'::jsonb)) <> 'array' THEN
    RAISE EXCEPTION 'Invalid custom sale';
  END IF;

  IF jsonb_array_length(p_ingredients) + jsonb_array_length(COALESCE(p_nonstock, '[]'::jsonb)) = 0 THEN
    RAISE EXCEPTION 'At least one ingredient is required';
  END IF;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_ingredients)
  LOOP
    v_stock_id := (v_item->>'stock_id')::uuid;
    v_qty := (v_item->>'quantity')::numeric * p_quantity;

    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Invalid stock ingredient quantity';
    END IF;

    SELECT quantity, cost_per_unit, name, unit
    INTO v_before, v_cost, v_name, v_unit
    FROM public.glur_stock
    WHERE shop_id = p_shop_id
      AND id = v_stock_id
      AND is_active
    FOR UPDATE;

    IF v_before IS NULL OR v_before < v_qty THEN
      RAISE EXCEPTION 'Insufficient stock for custom cocktail';
    END IF;

    v_after := v_before - v_qty;

    UPDATE public.glur_stock
    SET quantity = v_after,
        updated_at = now()
    WHERE shop_id = p_shop_id
      AND id = v_stock_id;

    v_total_cost := v_total_cost + (v_qty * v_cost);

    v_consumed := v_consumed || jsonb_build_array(jsonb_build_object(
      'stock_id', v_stock_id,
      'quantity', v_qty,
      'cost_per_unit', v_cost,
      'quantity_before', v_before,
      'quantity_after', v_after,
      'stock_name', v_name
    ));
  END LOOP;

  FOR v_item IN SELECT value FROM jsonb_array_elements(COALESCE(p_nonstock, '[]'::jsonb))
  LOOP
    v_catalog_id := (v_item->>'catalog_id')::uuid;
    v_qty := (v_item->>'quantity')::numeric * p_quantity;

    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Invalid non-stock ingredient quantity';
    END IF;

    SELECT
      c.name,
      c.unit,
      COALESCE(h.purchase_price, c.purchase_price),
      COALESCE(h.package_size, c.package_size)
    INTO v_name, v_unit, v_price, v_package
    FROM public.glur_cost_catalog c
    LEFT JOIN LATERAL (
      SELECT ch.purchase_price, ch.package_size
      FROM public.glur_cost_catalog_history ch
      WHERE ch.shop_id = c.shop_id
        AND ch.catalog_id = c.id
        AND ch.effective_date <= (now() AT TIME ZONE 'Asia/Bangkok')::date
      ORDER BY ch.effective_date DESC, ch.created_at DESC
      LIMIT 1
    ) h ON true
    WHERE c.shop_id = p_shop_id
      AND c.id = v_catalog_id;

    IF v_name IS NULL OR v_package IS NULL OR v_package <= 0 OR v_price IS NULL THEN
      RAISE EXCEPTION 'Non-stock cost item not found or has no price';
    END IF;

    v_unit_cost := v_price / v_package;
    v_total_cost := v_total_cost + (v_qty * v_unit_cost);

    v_snapshot := v_snapshot || jsonb_build_array(jsonb_build_object(
      'catalog_id', v_catalog_id,
      'name', v_name,
      'quantity', v_qty,
      'unit', v_unit,
      'cost_per_unit', v_unit_cost
    ));
  END LOOP;

  INSERT INTO public.glur_sales(
    shop_id, sold_by, recipe_name, quantity_sold, unit_price,
    total_amount, total_cost, note, nonstock_snapshot
  )
  VALUES (
    p_shop_id, v_uid, BTRIM(p_name), p_quantity, p_unit_price,
    p_unit_price * p_quantity, v_total_cost, p_note, v_snapshot
  )
  RETURNING id INTO v_sale_id;

  FOR v_row IN SELECT value FROM jsonb_array_elements(v_consumed)
  LOOP
    INSERT INTO public.glur_sale_ingredients(
      shop_id, sale_id, stock_id, quantity_used, cost_per_unit
    )
    VALUES (
      p_shop_id, v_sale_id,
      (v_row->>'stock_id')::uuid,
      (v_row->>'quantity')::numeric,
      (v_row->>'cost_per_unit')::numeric
    );

    INSERT INTO public.glur_stock_movements(
      shop_id, stock_id, movement_type, quantity_before, quantity_change,
      quantity_after, cost_per_unit_snapshot, reason, reference_id, created_by
    )
    VALUES (
      p_shop_id,
      (v_row->>'stock_id')::uuid,
      'sale',
      (v_row->>'quantity_before')::numeric,
      -((v_row->>'quantity')::numeric),
      (v_row->>'quantity_after')::numeric,
      (v_row->>'cost_per_unit')::numeric,
      'Custom sale: ' || BTRIM(p_name),
      v_sale_id,
      v_uid
    );
  END LOOP;

  INSERT INTO public.glur_sale_items(
    shop_id, sale_id, recipe_name, quantity, unit_price
  )
  VALUES (p_shop_id, v_sale_id, BTRIM(p_name), p_quantity, p_unit_price);

  RETURN v_sale_id;
END;
$function$;
