-- GLUR BAR Staging: explicit developer identity for the designated project owner.
-- Scope is intentionally limited to the TEST shop; Production remains unaffected.
create or replace function public.glur_is_developer(p_shop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select
    lower(coalesce(auth.jwt() ->> 'email','')) = 'gamelordnine90@gmail.com'
    and (p_shop_id is null or p_shop_id = 'e15ec9b2-3c5a-48a0-a927-cdb0c2a8d6af'::uuid);
$function$;

revoke all on function public.glur_is_developer(uuid) from public, anon;
grant execute on function public.glur_is_developer(uuid) to authenticated;
