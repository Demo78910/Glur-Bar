-- GLUR.BAR custom-cocktail idempotency (TEST rollout first)
-- The existing 7-argument implementation remains as an internal worker.
-- Authenticated clients must use the 8-argument idempotent entry point.

CREATE TABLE IF NOT EXISTS public.glur_idempotency_requests (
  shop_id uuid NOT NULL,
  request_key uuid NOT NULL,
  operation text NOT NULL,
  payload_hash text NOT NULL,
  response_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT glur_idempotency_requests_pkey PRIMARY KEY (shop_id, request_key)
);

ALTER TABLE public.glur_idempotency_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.glur_idempotency_requests FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.glur_idempotency_requests TO postgres, service_role;

CREATE OR REPLACE FUNCTION public.glur_record_custom_cocktail_v2(
  p_shop_id uuid,
  p_name text,
  p_unit_price numeric,
  p_quantity integer,
  p_ingredients jsonb,
  p_nonstock jsonb,
  p_note text,
  p_request_key uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_hash text;
  v_existing_operation text;
  v_existing_hash text;
  v_existing_response uuid;
  v_sale_id uuid;
BEGIN
  IF p_request_key IS NULL THEN
    RAISE EXCEPTION 'Request key is required';
  END IF;

  v_hash := md5(jsonb_build_object(
    'name', BTRIM(COALESCE(p_name, '')),
    'unit_price', p_unit_price,
    'quantity', p_quantity,
    'ingredients', COALESCE(p_ingredients, '[]'::jsonb),
    'nonstock', COALESCE(p_nonstock, '[]'::jsonb),
    'note', p_note
  )::text);

  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_shop_id::text || ':' || p_request_key::text, 0)
  );

  SELECT operation, payload_hash, response_id
  INTO v_existing_operation, v_existing_hash, v_existing_response
  FROM public.glur_idempotency_requests
  WHERE shop_id = p_shop_id
    AND request_key = p_request_key;

  IF FOUND THEN
    IF v_existing_operation <> 'custom_cocktail'
       OR v_existing_hash <> v_hash THEN
      RAISE EXCEPTION 'Request key was already used for a different payload';
    END IF;
    IF v_existing_response IS NULL THEN
      RAISE EXCEPTION 'Request is still incomplete; retry with the same request key';
    END IF;
    RETURN v_existing_response;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.glur_sales
    WHERE shop_id = p_shop_id AND request_key = p_request_key
  ) THEN
    RAISE EXCEPTION 'Request key is already used by another sale';
  END IF;

  INSERT INTO public.glur_idempotency_requests(
    shop_id, request_key, operation, payload_hash
  )
  VALUES (p_shop_id, p_request_key, 'custom_cocktail', v_hash);

  -- Call the previously deployed transactional worker. Its stock, cost,
  -- sale-ingredient and stock-movement writes remain one atomic transaction.
  v_sale_id := public.glur_record_custom_cocktail_v2(
    p_shop_id, p_name, p_unit_price, p_quantity,
    p_ingredients, p_nonstock, p_note
  );

  UPDATE public.glur_sales
  SET request_key = p_request_key
  WHERE shop_id = p_shop_id
    AND id = v_sale_id
    AND request_key IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Could not attach request key to custom sale';
  END IF;

  UPDATE public.glur_idempotency_requests
  SET response_id = v_sale_id
  WHERE shop_id = p_shop_id
    AND request_key = p_request_key;

  RETURN v_sale_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.glur_record_custom_cocktail_v2(
  uuid, text, numeric, integer, jsonb, jsonb, text
) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.glur_record_custom_cocktail_v2(
  uuid, text, numeric, integer, jsonb, jsonb, text, uuid
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.glur_record_custom_cocktail_v2(
  uuid, text, numeric, integer, jsonb, jsonb, text, uuid
) TO authenticated, service_role;
