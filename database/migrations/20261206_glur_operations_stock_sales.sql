-- GLUR.BAR operations migration mirror
-- Applied to GLUR-BAR-STAGING (kjgbhvdisgroxoypqytm) on 2026-12-06.
-- This file mirrors the deployed routines. Run only against a verified Staging project.

alter table public.glur_stock_receipts
 add column if not exists receipt_kind text not null default 'purchase',
 add column if not exists supplier text,
 add column if not exists cost_policy text not null default 'average',
 add column if not exists resulting_unit_cost numeric;

create table if not exists public.glur_monthly_stock_snapshots(
 id uuid primary key default gen_random_uuid(),
 shop_id uuid not null,
 snapshot_month date not null,
 stock_id uuid not null,
 stock_name text not null,
 unit text not null,
 quantity numeric not null,
 cost_per_unit numeric not null default 0,
 captured_at timestamptz not null default now(),
 captured_by uuid,
 unique(shop_id,snapshot_month,stock_id),
 foreign key(shop_id,stock_id) references public.glur_stock(shop_id,id) on delete restrict
);
alter table public.glur_monthly_stock_snapshots enable row level security;
drop policy if exists glur_monthly_stock_snapshots_member_read on public.glur_monthly_stock_snapshots;
create policy glur_monthly_stock_snapshots_member_read on public.glur_monthly_stock_snapshots
 for select to authenticated using(public.glur_is_shop_member(shop_id));

CREATE OR REPLACE FUNCTION public.glur_adjust_sale_ingredient(p_sale_id uuid, p_stock_id uuid, p_new_quantity numeric, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_line public.glur_sale_ingredients%rowtype;
 v_sale public.glur_sales%rowtype; v_stock public.glur_stock%rowtype;
 v_delta numeric; v_after numeric; v_id uuid; v_new_cost numeric;
begin
 if v_uid is null then raise exception 'Authentication required'; end if;
 select * into v_sale from public.glur_sales where id=p_sale_id for update;
 if not found or not public.glur_is_shop_manager(v_sale.shop_id) then raise exception 'Manager permission required'; end if;
 if p_new_quantity is null or p_new_quantity<0 or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Invalid correction'; end if;
 select * into v_line from public.glur_sale_ingredients where shop_id=v_sale.shop_id and sale_id=p_sale_id and stock_id=p_stock_id for update;
 if not found then raise exception 'Sale ingredient not found'; end if;
 if p_new_quantity=v_line.quantity_used then raise exception 'Quantity unchanged'; end if;
 select * into v_stock from public.glur_stock where shop_id=v_sale.shop_id and id=p_stock_id for update;
 v_delta:=v_line.quantity_used-p_new_quantity; v_after:=v_stock.quantity+v_delta;
 if v_after<0 then raise exception 'Correction would make stock negative'; end if;
 update public.glur_stock set quantity=v_after,updated_at=now() where shop_id=v_sale.shop_id and id=p_stock_id;
 update public.glur_sale_ingredients set quantity_used=p_new_quantity where id=v_line.id;
 insert into public.glur_stock_movements(shop_id,stock_id,movement_type,quantity_before,quantity_change,quantity_after,cost_per_unit_snapshot,reason,reference_id,created_by)
 values(v_sale.shop_id,p_stock_id,'sale_adjustment',v_stock.quantity,v_delta,v_after,v_line.cost_per_unit,'ปรับใช้จริง: '||btrim(p_reason),p_sale_id,v_uid);
 insert into public.glur_sale_adjustments(shop_id,sale_id,stock_id,quantity_before,quantity_after,reason,adjusted_by)
 values(v_sale.shop_id,p_sale_id,p_stock_id,v_line.quantity_used,p_new_quantity,btrim(p_reason),v_uid) returning id into v_id;
 select coalesce(sum(quantity_used*cost_per_unit),0) into v_new_cost from public.glur_sale_ingredients where shop_id=v_sale.shop_id and sale_id=p_sale_id;
 v_new_cost:=v_new_cost+coalesce((select sum(coalesce((x->>'quantity')::numeric,0)*coalesce((x->>'cost_per_unit')::numeric,0)) from jsonb_array_elements(coalesce(v_sale.nonstock_snapshot,'[]'::jsonb)) x),0);
 update public.glur_sales set total_cost=v_new_cost where id=p_sale_id and shop_id=v_sale.shop_id;
 insert into public.glur_activity_audit(shop_id,actor_user_id,action,entity_table,entity_id,details)
 values(v_sale.shop_id,v_uid,'sale_ingredient_corrected','glur_sales',p_sale_id::text,
 jsonb_build_object('stock_id',p_stock_id,'old_quantity',v_line.quantity_used,'new_quantity',p_new_quantity,'reason',p_reason,'adjustment_id',v_id));
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION public.glur_adjust_stock(p_shop_id uuid, p_stock_id uuid, p_name text, p_quantity numeric, p_cost_per_unit numeric, p_min_quantity numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_old public.glur_stock%rowtype; v_after numeric; v_id uuid;
begin
 if v_uid is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if nullif(btrim(p_name),'') is null or p_quantity is null or p_quantity<0 or p_cost_per_unit is null or p_cost_per_unit<0 or p_min_quantity is null or p_min_quantity<0 then raise exception 'Invalid stock values'; end if;
 select * into v_old from public.glur_stock where shop_id=p_shop_id and id=p_stock_id for update;
 if not found then raise exception 'Stock item not found'; end if;
 update public.glur_stock set name=btrim(p_name),quantity=p_quantity,cost_per_unit=p_cost_per_unit,min_quantity=p_min_quantity,updated_at=now()
 where shop_id=p_shop_id and id=p_stock_id returning id into v_id;
 if p_quantity<>v_old.quantity then
  insert into public.glur_stock_movements(shop_id,stock_id,movement_type,quantity_before,quantity_change,quantity_after,cost_per_unit_snapshot,reason,created_by)
  values(p_shop_id,p_stock_id,'manual_adjustment',v_old.quantity,p_quantity-v_old.quantity,p_quantity,p_cost_per_unit,'ปรับยอดสต๊อกโดยผู้จัดการ',v_uid);
 end if;
 if p_cost_per_unit<>v_old.cost_per_unit then
  insert into public.glur_cost_history(shop_id,stock_id,effective_on,cost_per_unit,created_by,note)
  values(p_shop_id,p_stock_id,(now() at time zone 'Asia/Bangkok')::date,p_cost_per_unit,v_uid,'ปรับต้นทุนต่อหน่วยจากหน้าสต๊อก');
 end if;
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION public.glur_manual_consumption(p_shop_id uuid, p_stock_id uuid, p_quantity numeric, p_purpose text, p_note text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_before numeric; v_cost numeric; v_id uuid;
begin
 if v_uid is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 if not public.glur_stock_allowed(p_shop_id,'stock_use') then raise exception 'Stock use permission required'; end if;
 if p_quantity is null or p_quantity<=0 or p_purpose not in ('garnish','juice','prep','other') then raise exception 'Invalid consumption'; end if;
 select quantity,cost_per_unit into v_before,v_cost from public.glur_stock where shop_id=p_shop_id and id=p_stock_id and is_active for update;
 if v_before is null or v_before<p_quantity then raise exception 'Insufficient stock'; end if;
 update public.glur_stock set quantity=quantity-p_quantity,updated_at=now() where shop_id=p_shop_id and id=p_stock_id;
 insert into public.glur_stock_movements(shop_id,stock_id,movement_type,quantity_before,quantity_change,quantity_after,cost_per_unit_snapshot,reason,created_by)
 values(p_shop_id,p_stock_id,'manual_adjustment',v_before,-p_quantity,v_before-p_quantity,v_cost,
 'ใช้จริง: '||p_purpose||case when nullif(btrim(p_note),'') is null then '' else ' | '||btrim(p_note) end,v_uid)
 returning id into v_id;
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION public.glur_receive_stock_on_business_date(p_shop_id uuid, p_stock_id uuid, p_quantity numeric, p_total_cost numeric, p_receipt_kind text, p_supplier text, p_note text, p_cost_policy text, p_request_key uuid, p_business_date date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_id uuid; v_ts timestamptz;
begin
 if auth.uid() is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if p_business_date is null or p_business_date>(now() at time zone 'Asia/Bangkok')::date then raise exception 'Invalid receipt date'; end if;
 v_id:=public.glur_receive_stock_v2(p_shop_id,p_stock_id,p_quantity,p_total_cost,p_receipt_kind,p_supplier,p_note,p_cost_policy,p_request_key);
 v_ts:=(p_business_date::timestamp+interval '12 hours') at time zone 'Asia/Bangkok';
 update public.glur_stock_receipts set received_at=v_ts where id=v_id and shop_id=p_shop_id;
 update public.glur_stock_movements set created_at=v_ts where reference_id=v_id and shop_id=p_shop_id and movement_type='receipt';
 update public.glur_cost_history set effective_on=p_business_date where shop_id=p_shop_id and stock_id=p_stock_id and created_by=auth.uid() and note='Stock receipt '||v_id::text;
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION public.glur_receive_stock_v2(p_shop_id uuid, p_stock_id uuid, p_quantity numeric, p_total_cost numeric, p_receipt_kind text, p_supplier text, p_note text, p_cost_policy text, p_request_key uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_receipt uuid; v_before numeric; v_old_cost numeric; v_new_cost numeric; v_unit_cost numeric; v_after numeric;
begin
 if v_uid is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if p_quantity is null or p_quantity<=0 or p_total_cost is null or p_total_cost<0 or p_request_key is null then raise exception 'Invalid receipt'; end if;
 if coalesce(p_receipt_kind,'purchase') not in ('purchase','gift') then raise exception 'Invalid receipt kind'; end if;
 if coalesce(p_cost_policy,'average') not in ('average','new','keep') then raise exception 'Invalid cost policy'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text||':'||p_request_key::text,0));
 select id into v_receipt from public.glur_stock_receipts where shop_id=p_shop_id and note like '%[request:'||p_request_key::text||']%';
 if v_receipt is not null then return v_receipt; end if;
 select quantity,cost_per_unit into v_before,v_old_cost from public.glur_stock where shop_id=p_shop_id and id=p_stock_id for update;
 if v_before is null then raise exception 'Stock item not found'; end if;
 v_unit_cost:=p_total_cost/p_quantity; v_after:=v_before+p_quantity;
 if p_cost_policy='keep' and v_before>0 then v_new_cost:=v_old_cost;
 elsif p_cost_policy='new' or v_before=0 then v_new_cost:=v_unit_cost;
 else v_new_cost:=((v_before*v_old_cost)+p_total_cost)/v_after; end if;
 insert into public.glur_stock_receipts(shop_id,stock_id,quantity,unit_cost,supplier_name,supplier,note,received_by,receipt_kind,cost_policy,resulting_unit_cost)
 values(p_shop_id,p_stock_id,p_quantity,v_unit_cost,p_supplier,p_supplier,concat_ws(' ',p_note,'[request:'||p_request_key::text||']'),v_uid,coalesce(p_receipt_kind,'purchase'),coalesce(p_cost_policy,'average'),v_new_cost)
 returning id into v_receipt;
 update public.glur_stock set quantity=v_after,cost_per_unit=v_new_cost,is_estimated_cost=false,updated_at=now() where shop_id=p_shop_id and id=p_stock_id;
 insert into public.glur_stock_movements(shop_id,stock_id,movement_type,quantity_before,quantity_change,quantity_after,cost_per_unit_snapshot,reason,reference_id,created_by)
 values(p_shop_id,p_stock_id,'receipt',v_before,p_quantity,v_after,v_new_cost,coalesce(p_note,'Stock receipt'),v_receipt,v_uid);
 insert into public.glur_cost_history(shop_id,stock_id,cost_per_unit,created_by,note)
 values(p_shop_id,p_stock_id,v_new_cost,v_uid,'Stock receipt '||v_receipt::text);
 return v_receipt;
end $function$


CREATE OR REPLACE FUNCTION public.glur_record_sales_batch(p_shop_id uuid, p_items jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
 v_item jsonb;
 v_result jsonb:='[]'::jsonb;
 v_sale_id uuid;
 v_recipe_id uuid;
 v_quantity integer;
 v_note text;
 v_request_key uuid;
 v_mode text;
 v_unit_price numeric;
 v_count integer:=0;
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then
   raise exception 'Not authorized';
 end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then
   raise exception 'At least one sale item is required';
 end if;
 if jsonb_array_length(p_items)>100 then
   raise exception 'A batch may contain at most 100 menu lines';
 end if;
 for v_item in select value from jsonb_array_elements(p_items)
 loop
   v_count:=v_count+1;
   begin
     v_recipe_id:=(v_item->>'recipe_id')::uuid;
     v_quantity:=(v_item->>'quantity')::integer;
     v_request_key:=(v_item->>'request_key')::uuid;
     v_unit_price:=(v_item->>'unit_price')::numeric;
   exception when others then
     raise exception 'Invalid sale item at position %',v_count;
   end;
   v_note:=nullif(v_item->>'note','');
   v_mode:=coalesce(nullif(v_item->>'mode',''),'normal');
   if v_recipe_id is null or v_quantity is null or v_quantity<=0
      or v_request_key is null or v_unit_price is null or v_unit_price<0 then
     raise exception 'Invalid sale item at position %',v_count;
   end if;
   if v_mode not in ('normal','ent','custom') then
     raise exception 'Invalid sale mode at position %',v_count;
   end if;
   v_sale_id:=public.glur_record_sale_priced(
     p_shop_id,v_recipe_id,v_quantity,
     case when v_mode='ent' and coalesce(v_note,'') not like '[ENT]%' then '[ENT]'||case when v_note is null then '' else ' '||v_note end else v_note end,
     v_request_key,v_mode,v_unit_price
   );
   v_result:=v_result||jsonb_build_array(jsonb_build_object(
     'recipe_id',v_recipe_id,'quantity',v_quantity,'sale_id',v_sale_id,'request_key',v_request_key
   ));
 end loop;
 return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.glur_review_manual_consumption(p_shop_id uuid, p_movement_id uuid, p_new_quantity numeric, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_base public.glur_stock_movements%rowtype;
 v_old numeric; v_delta numeric; v_before numeric; v_after numeric; v_cost numeric; v_id uuid;
begin
 if v_uid is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if p_new_quantity is null or p_new_quantity<0 or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Invalid correction'; end if;
 select * into v_base from public.glur_stock_movements where id=p_movement_id and shop_id=p_shop_id and movement_type='manual_adjustment' and reason like 'ใช้จริง:%' for update;
 if not found then raise exception 'Original manual usage not found'; end if;
 select abs(v_base.quantity_change)-coalesce(sum(quantity_change),0) into v_old
 from public.glur_stock_movements where shop_id=p_shop_id and reference_id=p_movement_id and movement_type='sale_adjustment';
 if p_new_quantity=v_old then raise exception 'Quantity unchanged'; end if;
 v_delta:=v_old-p_new_quantity;
 select quantity,cost_per_unit into v_before,v_cost from public.glur_stock where shop_id=p_shop_id and id=v_base.stock_id for update;
 v_after:=v_before+v_delta;
 if v_after<0 then raise exception 'Correction would make stock negative'; end if;
 update public.glur_stock set quantity=v_after,updated_at=now() where shop_id=p_shop_id and id=v_base.stock_id;
 insert into public.glur_stock_movements(shop_id,stock_id,movement_type,quantity_before,quantity_change,quantity_after,cost_per_unit_snapshot,reason,reference_id,created_by)
 values(p_shop_id,v_base.stock_id,'sale_adjustment',v_before,v_delta,v_after,v_cost,'แก้ใช้จริง: '||btrim(p_reason),p_movement_id,v_uid) returning id into v_id;
 insert into public.glur_activity_audit(shop_id,actor_user_id,action,entity_table,entity_id,details)
 values(p_shop_id,v_uid,'manual_consumption_corrected','glur_stock_movements',p_movement_id::text,
 jsonb_build_object('old_quantity',v_old,'new_quantity',p_new_quantity,'stock_delta',v_delta,'reason',p_reason,'correction_movement_id',v_id));
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION public.glur_save_recipe_cost_version(p_shop_id uuid, p_recipe_id uuid, p_effective_on date, p_note text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_recipe public.glur_recipes%rowtype; v_cost numeric:=0; v_details jsonb;
begin
 if v_uid is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if p_effective_on is null or p_effective_on>(now() at time zone 'Asia/Bangkok')::date then raise exception 'Invalid effective date'; end if;
 select * into v_recipe from public.glur_recipes where shop_id=p_shop_id and id=p_recipe_id;
 if not found then raise exception 'Recipe not found'; end if;
 select coalesce(sum(ri.quantity*s.cost_per_unit),0),
  coalesce(jsonb_agg(jsonb_build_object('stock_id',s.id,'name',s.name,'quantity',ri.quantity,'unit',s.unit,'cost_per_unit',s.cost_per_unit)),'[]'::jsonb)
 into v_cost,v_details from public.glur_recipe_ingredients ri join public.glur_stock s on s.shop_id=ri.shop_id and s.id=ri.stock_id
 where ri.shop_id=p_shop_id and ri.recipe_id=p_recipe_id;
 v_details:=jsonb_build_object('stock_ingredients',v_details,'nonstock_ingredients',
  coalesce((select jsonb_agg(jsonb_build_object('name',name,'quantity',quantity,'unit',unit,'cost_per_unit',coalesce(cost_per_unit,0))) from public.glur_recipe_nonstock_ingredients where shop_id=p_shop_id and recipe_id=p_recipe_id),'[]'::jsonb),
  'note',p_note);
 v_cost:=v_cost+coalesce((select sum(quantity*coalesce(cost_per_unit,0)) from public.glur_recipe_nonstock_ingredients where shop_id=p_shop_id and recipe_id=p_recipe_id),0);
 insert into public.glur_recipe_cost_versions(shop_id,recipe_id,effective_on,cost_per_serving,selling_price,details,created_by)
 values(p_shop_id,p_recipe_id,p_effective_on,v_cost,v_recipe.selling_price,v_details,v_uid);
 return 1;
end $function$


CREATE OR REPLACE FUNCTION public.glur_usage_review_history(p_shop_id uuid, p_movement_id uuid)
 RETURNS TABLE(created_at timestamp with time zone, quantity_before numeric, quantity_after numeric, reason text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if auth.uid() is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 return query
 select m.created_at,m.quantity_before,m.quantity_after,m.reason from public.glur_stock_movements m
 where m.shop_id=p_shop_id and (m.id=p_movement_id or m.reference_id=p_movement_id)
 order by m.created_at desc;
end $function$


CREATE OR REPLACE FUNCTION public.glur_usage_review_list(p_shop_id uuid, p_limit integer DEFAULT 100)
 RETURNS TABLE(movement_id uuid, stock_id uuid, stock_name text, stock_unit text, logged_at timestamp with time zone, reason text, logged_quantity numeric, current_quantity numeric, review_count integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if auth.uid() is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 return query
 select m.id,m.stock_id,s.name,s.unit,m.created_at,m.reason,abs(m.quantity_change),
  abs(m.quantity_change)-coalesce(sum(c.quantity_change),0),count(c.id)::integer
 from public.glur_stock_movements m join public.glur_stock s on s.shop_id=m.shop_id and s.id=m.stock_id
 left join public.glur_stock_movements c on c.shop_id=m.shop_id and c.reference_id=m.id and c.movement_type='sale_adjustment'
 where m.shop_id=p_shop_id and m.movement_type='manual_adjustment' and m.reason like 'ใช้จริง:%'
 group by m.id,s.name,s.unit order by m.created_at desc limit greatest(1,least(coalesce(p_limit,100),500));
end $function$


revoke all on function public.glur_record_sales_batch(uuid,jsonb) from public,anon;
grant execute on function public.glur_record_sales_batch(uuid,jsonb) to authenticated;
revoke all on function public.glur_receive_stock_v2(uuid,uuid,numeric,numeric,text,text,text,text,uuid) from public,anon;
grant execute on function public.glur_receive_stock_v2(uuid,uuid,numeric,numeric,text,text,text,text,uuid) to authenticated;
revoke all on function public.glur_receive_stock_on_business_date(uuid,uuid,numeric,numeric,text,text,text,text,uuid,date) from public,anon;
grant execute on function public.glur_receive_stock_on_business_date(uuid,uuid,numeric,numeric,text,text,text,text,uuid,date) to authenticated;
revoke all on function public.glur_adjust_stock(uuid,uuid,text,numeric,numeric,numeric) from public,anon;
grant execute on function public.glur_adjust_stock(uuid,uuid,text,numeric,numeric,numeric) to authenticated;
revoke all on function public.glur_manual_consumption(uuid,uuid,numeric,text,text) from public,anon;
grant execute on function public.glur_manual_consumption(uuid,uuid,numeric,text,text) to authenticated;
revoke all on function public.glur_review_manual_consumption(uuid,uuid,numeric,text) from public,anon;
grant execute on function public.glur_review_manual_consumption(uuid,uuid,numeric,text) to authenticated;
revoke all on function public.glur_usage_review_list(uuid,integer) from public,anon;
grant execute on function public.glur_usage_review_list(uuid,integer) to authenticated;
revoke all on function public.glur_usage_review_history(uuid,uuid) from public,anon;
grant execute on function public.glur_usage_review_history(uuid,uuid) to authenticated;
revoke all on function public.glur_adjust_sale_ingredient(uuid,uuid,numeric,text) from public,anon;
grant execute on function public.glur_adjust_sale_ingredient(uuid,uuid,numeric,text) to authenticated;
revoke all on function public.glur_save_recipe_cost_version(uuid,uuid,date,text) from public,anon;
grant execute on function public.glur_save_recipe_cost_version(uuid,uuid,date,text) to authenticated;


-- Custom cocktail costing includes non-stock catalog items; only those are stored in nonstock_snapshot.
CREATE OR REPLACE FUNCTION public.glur_record_custom_cocktail_v2(p_shop_id uuid, p_name text, p_unit_price numeric, p_quantity integer, p_ingredients jsonb, p_nonstock jsonb, p_note text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
 v_uid uuid:=auth.uid();v_sale_id uuid;v_item jsonb;v_stock_id uuid;v_catalog_id uuid;
 v_qty numeric;v_before numeric;v_cost numeric;v_total_cost numeric:=0;v_snapshot jsonb:='[]'::jsonb;
 v_name text;v_unit text;v_package numeric;v_price numeric;v_unit_cost numeric;
begin
 if v_uid is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 if nullif(btrim(p_name),'') is null or p_unit_price is null or p_unit_price<0 or p_quantity is null or p_quantity<=0
  or jsonb_typeof(p_ingredients)<>'array' or jsonb_typeof(coalesce(p_nonstock,'[]'::jsonb))<>'array' then raise exception 'Invalid custom sale'; end if;
 if jsonb_array_length(p_ingredients)+jsonb_array_length(coalesce(p_nonstock,'[]'::jsonb))=0 then raise exception 'At least one ingredient is required'; end if;
 for v_item in select value from jsonb_array_elements(p_ingredients) loop
  v_stock_id:=(v_item->>'stock_id')::uuid; v_qty:=(v_item->>'quantity')::numeric*p_quantity;
  if v_qty<=0 then raise exception 'Invalid stock ingredient quantity'; end if;
  select quantity,cost_per_unit into v_before,v_cost from public.glur_stock where shop_id=p_shop_id and id=v_stock_id and is_active for update;
  if v_before is null or v_before<v_qty then raise exception 'Insufficient stock for custom cocktail'; end if;
  update public.glur_stock set quantity=quantity-v_qty,updated_at=now() where shop_id=p_shop_id and id=v_stock_id;
  v_total_cost:=v_total_cost+v_qty*v_cost;
 end loop;
 for v_item in select value from jsonb_array_elements(coalesce(p_nonstock,'[]'::jsonb)) loop
  v_catalog_id:=(v_item->>'catalog_id')::uuid; v_qty:=(v_item->>'quantity')::numeric*p_quantity;
  if v_qty<=0 then raise exception 'Invalid non-stock ingredient quantity'; end if;
  select c.name,c.unit,coalesce(h.purchase_price,c.purchase_price),coalesce(h.package_size,c.package_size)
  into v_name,v_unit,v_price,v_package
  from public.glur_cost_catalog c
  left join lateral (select ch.purchase_price,ch.package_size from public.glur_cost_catalog_history ch
    where ch.shop_id=c.shop_id and ch.catalog_id=c.id and ch.effective_date<=(now() at time zone 'Asia/Bangkok')::date
    order by ch.effective_date desc,ch.created_at desc limit 1) h on true
  where c.shop_id=p_shop_id and c.id=v_catalog_id;
  if v_name is null or v_package is null or v_package<=0 or v_price is null then raise exception 'Non-stock cost item not found or has no price'; end if;
  v_unit_cost:=v_price/v_package;
  v_total_cost:=v_total_cost+v_qty*v_unit_cost;
  v_snapshot:=v_snapshot||jsonb_build_array(jsonb_build_object('catalog_id',v_catalog_id,'name',v_name,'quantity',v_qty,'unit',v_unit,'cost_per_unit',v_unit_cost));
 end loop;
 insert into public.glur_sales(shop_id,sold_by,recipe_name,quantity_sold,unit_price,total_amount,total_cost,note,nonstock_snapshot)
 values(p_shop_id,v_uid,btrim(p_name),p_quantity,p_unit_price,p_unit_price*p_quantity,v_total_cost,p_note,v_snapshot)
 returning id into v_sale_id;
 for v_item in select value from jsonb_array_elements(p_ingredients) loop
  v_stock_id:=(v_item->>'stock_id')::uuid; v_qty:=(v_item->>'quantity')::numeric*p_quantity;
  select cost_per_unit into v_cost from public.glur_stock where shop_id=p_shop_id and id=v_stock_id;
  insert into public.glur_sale_ingredients(shop_id,sale_id,stock_id,quantity_used,cost_per_unit)
  values(p_shop_id,v_sale_id,v_stock_id,v_qty,v_cost);
  update public.glur_stock_movements set reference_id=v_sale_id
  where shop_id=p_shop_id and stock_id=v_stock_id and created_by=v_uid and reason='Custom sale: '||btrim(p_name)
   and reference_id is null and created_at>=now()-interval '10 seconds';
 end loop;
 insert into public.glur_sale_items(shop_id,sale_id,recipe_name,quantity,unit_price)
 values(p_shop_id,v_sale_id,btrim(p_name),p_quantity,p_unit_price);
 return v_sale_id;
end $function$

revoke all on function public.glur_record_custom_cocktail_v2(uuid,text,numeric,integer,jsonb,jsonb,text) from public,anon;
grant execute on function public.glur_record_custom_cocktail_v2(uuid,text,numeric,integer,jsonb,jsonb,text) to authenticated;
