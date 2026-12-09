-- Explicitly reject missing JWT subjects before role comparisons in member-permission RPCs.
CREATE OR REPLACE FUNCTION public.glur_get_member_permissions(
  p_shop_id uuid,
  p_target_user uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_role text;
  v_target text;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  SELECT role INTO v_role FROM public.glur_members
  WHERE shop_id=p_shop_id AND user_id=auth.uid();
  IF v_role NOT IN ('owner','manager') THEN
    RAISE EXCEPTION 'Owner/Manager only';
  END IF;
  SELECT role INTO v_target FROM public.glur_members
  WHERE shop_id=p_shop_id AND user_id=p_target_user;
  IF v_target IS NULL THEN RAISE EXCEPTION 'Target not in shop'; END IF;
  IF v_target IN ('owner','manager') THEN RETURN '{}'::jsonb; END IF;
  SELECT COALESCE(jsonb_object_agg(permission_key,allowed),'{}'::jsonb)
  INTO v_result FROM public.glur_member_permissions
  WHERE shop_id=p_shop_id AND user_id=p_target_user;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.glur_set_member_permissions(
  p_shop_id uuid,
  p_target_user uuid,
  p_permissions jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_role text;
  v_target_role text;
  item record;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  SELECT role INTO v_role FROM public.glur_members
  WHERE shop_id=p_shop_id AND user_id=auth.uid();
  IF v_role NOT IN ('owner','manager') THEN
    RAISE EXCEPTION 'Owner/Manager only';
  END IF;
  SELECT role INTO v_target_role FROM public.glur_members
  WHERE shop_id=p_shop_id AND user_id=p_target_user;
  IF v_target_role IS NULL OR v_target_role IN ('owner','manager') THEN
    RAISE EXCEPTION 'Target cannot be changed';
  END IF;
  IF jsonb_typeof(p_permissions)<>'object' THEN
    RAISE EXCEPTION 'Permissions must be an object';
  END IF;
  IF v_role='manager' THEN
    FOR item IN SELECT key,value FROM jsonb_each(p_permissions) LOOP
      IF COALESCE((item.value#>>'{}')::boolean,false)
         AND NOT COALESCE(public.glur_stock_allowed(p_shop_id,item.key),false) THEN
        RAISE EXCEPTION 'Cannot grant permission beyond your own access: %',item.key;
      END IF;
    END LOOP;
  END IF;
  DELETE FROM public.glur_member_permissions
  WHERE shop_id=p_shop_id AND user_id=p_target_user;
  INSERT INTO public.glur_member_permissions(shop_id,user_id,permission_key,allowed)
  SELECT p_shop_id,p_target_user,key,(value#>>'{}')::boolean
  FROM jsonb_each(p_permissions)
  WHERE jsonb_typeof(value)='boolean';
END;
$function$;