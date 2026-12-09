-- GLUR.BAR shared schema alignment for dual TEST/LIVE deployments.
-- Safe additive changes only. No business rows are deleted or reset.
-- LIVE previously lacked these columns while TEST already had them.

ALTER TABLE public.glur_sales
  ADD COLUMN IF NOT EXISTS request_key uuid;

CREATE UNIQUE INDEX IF NOT EXISTS glur_sales_shop_request_key_uidx
  ON public.glur_sales (shop_id, request_key)
  WHERE request_key IS NOT NULL;

ALTER TABLE public.glur_stock
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

ALTER TABLE public.glur_sale_ingredients
  ADD COLUMN IF NOT EXISTS shop_id uuid;

-- Backfill the new shop scope from the owning sale. Orphaned rows stop the migration.
UPDATE public.glur_sale_ingredients i
SET shop_id = s.shop_id
FROM public.glur_sales s
WHERE s.id = i.sale_id
  AND i.shop_id IS NULL;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.glur_sale_ingredients
    WHERE shop_id IS NULL
  ) THEN
    RAISE EXCEPTION 'Cannot enforce sale ingredient shop scope: unresolved rows remain';
  END IF;
END
$$;

ALTER TABLE public.glur_sale_ingredients
  ALTER COLUMN shop_id SET NOT NULL;

CREATE INDEX IF NOT EXISTS glur_sale_ingredients_shop_sale_idx
  ON public.glur_sale_ingredients (shop_id, sale_id);
