-- One-time acceptance check for the unified TEST/LIVE baseline.
-- Run against the single Glur-Bar Supabase project after the environment migration.
DO $$
DECLARE
  v_test constant uuid := 'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af';
  v_live constant uuid := 'bdd83213-8d38-42d7-bd35-835506dc25ac';
  v_owner uuid;
BEGIN
  SELECT user_id INTO v_owner
  FROM public.glur_usernames
  WHERE username='owner002';

  IF v_owner IS NULL THEN RAISE EXCEPTION 'owner002 username mapping missing'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.glur_system_developers WHERE user_id=v_owner)
    THEN RAISE EXCEPTION 'owner002 developer registry missing'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.glur_members WHERE shop_id=v_test AND user_id=v_owner AND role='owner')
    THEN RAISE EXCEPTION 'owner002 TEST owner membership missing'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.glur_members WHERE shop_id=v_live AND user_id=v_owner AND role='owner')
    THEN RAISE EXCEPTION 'owner002 LIVE owner membership missing'; END IF;

  IF (SELECT count(*) FROM public.glur_stock WHERE shop_id=v_test) <> 66
    THEN RAISE EXCEPTION 'TEST stock baseline should contain 66 items'; END IF;
  IF (SELECT coalesce(sum(quantity),0) FROM public.glur_stock WHERE shop_id=v_test) <> 0
    THEN RAISE EXCEPTION 'TEST stock quantities are not zero'; END IF;
  IF (SELECT count(*) FROM public.glur_recipes WHERE shop_id=v_test) <> 58
    THEN RAISE EXCEPTION 'TEST recipe baseline should contain 58 recipes'; END IF;
  IF (SELECT count(*) FROM public.glur_recipe_ingredients WHERE shop_id=v_test) <> 120
    THEN RAISE EXCEPTION 'TEST recipe ingredient baseline mismatch'; END IF;
  IF (SELECT count(*) FROM public.glur_recipe_nonstock_ingredients WHERE shop_id=v_test) <> 66
    THEN RAISE EXCEPTION 'TEST non-stock ingredient baseline mismatch'; END IF;
  IF (SELECT count(*) FROM public.glur_cost_catalog WHERE shop_id=v_test) <> 18
    THEN RAISE EXCEPTION 'TEST cost catalogue baseline mismatch'; END IF;

  IF EXISTS (SELECT 1 FROM public.glur_sales WHERE shop_id=v_test)
    OR EXISTS (SELECT 1 FROM public.glur_stock_movements WHERE shop_id=v_test)
    OR EXISTS (SELECT 1 FROM public.glur_stock_receipts WHERE shop_id=v_test)
    OR EXISTS (SELECT 1 FROM public.glur_daily_closings WHERE shop_id=v_test)
    OR EXISTS (SELECT 1 FROM public.glur_expenses WHERE shop_id=v_test)
    THEN RAISE EXCEPTION 'TEST operational history should be empty at baseline'; END IF;

  IF EXISTS (
    SELECT id FROM public.glur_stock WHERE shop_id=v_test
    INTERSECT
    SELECT id FROM public.glur_stock WHERE shop_id=v_live
  ) THEN RAISE EXCEPTION 'Stock primary keys are shared across shop scopes'; END IF;

  IF EXISTS (
    SELECT id FROM public.glur_recipes WHERE shop_id=v_test
    INTERSECT
    SELECT id FROM public.glur_recipes WHERE shop_id=v_live
  ) THEN RAISE EXCEPTION 'Recipe primary keys are shared across shop scopes'; END IF;

  IF EXISTS (
    (SELECT name,unit,cost_per_unit,min_quantity,category,subcategory,is_active,estimated_cost
     FROM public.glur_stock WHERE shop_id=v_live
     EXCEPT
     SELECT name,unit,cost_per_unit,min_quantity,category,subcategory,is_active,estimated_cost
     FROM public.glur_stock WHERE shop_id=v_test)
    UNION ALL
    (SELECT name,unit,cost_per_unit,min_quantity,category,subcategory,is_active,estimated_cost
     FROM public.glur_stock WHERE shop_id=v_test
     EXCEPT
     SELECT name,unit,cost_per_unit,min_quantity,category,subcategory,is_active,estimated_cost
     FROM public.glur_stock WHERE shop_id=v_live)
  ) THEN RAISE EXCEPTION 'TEST/LIVE stock catalogue differs'; END IF;


  IF EXISTS (
    (SELECT r.name,s.name,i.quantity,i.display_unit,i.display_quantity,i.conversion_factor
     FROM public.glur_recipe_ingredients i
     JOIN public.glur_recipes r ON r.id=i.recipe_id AND r.shop_id=i.shop_id
     JOIN public.glur_stock s ON s.id=i.stock_id AND s.shop_id=i.shop_id
     WHERE i.shop_id=v_live
     EXCEPT
     SELECT r.name,s.name,i.quantity,i.display_unit,i.display_quantity,i.conversion_factor
     FROM public.glur_recipe_ingredients i
     JOIN public.glur_recipes r ON r.id=i.recipe_id AND r.shop_id=i.shop_id
     JOIN public.glur_stock s ON s.id=i.stock_id AND s.shop_id=i.shop_id
     WHERE i.shop_id=v_test)
    UNION ALL
    (SELECT r.name,s.name,i.quantity,i.display_unit,i.display_quantity,i.conversion_factor
     FROM public.glur_recipe_ingredients i
     JOIN public.glur_recipes r ON r.id=i.recipe_id AND r.shop_id=i.shop_id
     JOIN public.glur_stock s ON s.id=i.stock_id AND s.shop_id=i.shop_id
     WHERE i.shop_id=v_test
     EXCEPT
     SELECT r.name,s.name,i.quantity,i.display_unit,i.display_quantity,i.conversion_factor
     FROM public.glur_recipe_ingredients i
     JOIN public.glur_recipes r ON r.id=i.recipe_id AND r.shop_id=i.shop_id
     JOIN public.glur_stock s ON s.id=i.stock_id AND s.shop_id=i.shop_id
     WHERE i.shop_id=v_live)
  ) THEN RAISE EXCEPTION 'TEST/LIVE stock-based recipe ingredients differ'; END IF;

  IF EXISTS (
    (SELECT r.name,n.name,n.quantity,n.unit,n.cost_per_unit,n.purchase_price,n.package_size
     FROM public.glur_recipe_nonstock_ingredients n
     JOIN public.glur_recipes r ON r.id=n.recipe_id AND r.shop_id=n.shop_id
     WHERE n.shop_id=v_live
     EXCEPT
     SELECT r.name,n.name,n.quantity,n.unit,n.cost_per_unit,n.purchase_price,n.package_size
     FROM public.glur_recipe_nonstock_ingredients n
     JOIN public.glur_recipes r ON r.id=n.recipe_id AND r.shop_id=n.shop_id
     WHERE n.shop_id=v_test)
    UNION ALL
    (SELECT r.name,n.name,n.quantity,n.unit,n.cost_per_unit,n.purchase_price,n.package_size
     FROM public.glur_recipe_nonstock_ingredients n
     JOIN public.glur_recipes r ON r.id=n.recipe_id AND r.shop_id=n.shop_id
     WHERE n.shop_id=v_test
     EXCEPT
     SELECT r.name,n.name,n.quantity,n.unit,n.cost_per_unit,n.purchase_price,n.package_size
     FROM public.glur_recipe_nonstock_ingredients n
     JOIN public.glur_recipes r ON r.id=n.recipe_id AND r.shop_id=n.shop_id
     WHERE n.shop_id=v_live)
  ) THEN RAISE EXCEPTION 'TEST/LIVE non-stock recipe ingredients differ'; END IF;

  IF EXISTS (
    (SELECT name,unit,purchase_price,package_size
     FROM public.glur_cost_catalog WHERE shop_id=v_live
     EXCEPT
     SELECT name,unit,purchase_price,package_size
     FROM public.glur_cost_catalog WHERE shop_id=v_test)
    UNION ALL
    (SELECT name,unit,purchase_price,package_size
     FROM public.glur_cost_catalog WHERE shop_id=v_test
     EXCEPT
     SELECT name,unit,purchase_price,package_size
     FROM public.glur_cost_catalog WHERE shop_id=v_live)
  ) THEN RAISE EXCEPTION 'TEST/LIVE cost catalogue differs'; END IF;

  IF EXISTS (
    (SELECT name,selling_price,category,description,method,technique,glassware,garnish,notes,image_path,is_active
     FROM public.glur_recipes WHERE shop_id=v_live
     EXCEPT
     SELECT name,selling_price,category,description,method,technique,glassware,garnish,notes,image_path,is_active
     FROM public.glur_recipes WHERE shop_id=v_test)
    UNION ALL
    (SELECT name,selling_price,category,description,method,technique,glassware,garnish,notes,image_path,is_active
     FROM public.glur_recipes WHERE shop_id=v_test
     EXCEPT
     SELECT name,selling_price,category,description,method,technique,glassware,garnish,notes,image_path,is_active
     FROM public.glur_recipes WHERE shop_id=v_live)
  ) THEN RAISE EXCEPTION 'TEST/LIVE recipe catalogue differs'; END IF;
END $$;
