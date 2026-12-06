-- GLUR.BAR reporting and closing migration mirror
-- Applied to GLUR-BAR-STAGING (kjgbhvdisgroxoypqytm) on 2026-12-06.
-- Mirrors the deployed daily/monthly reporting, snapshot and closing routines.
CREATE OR REPLACE FUNCTION public.glur_capture_monthly_stock(p_shop_id uuid, p_month date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_month date:=date_trunc('month',p_month)::date; v_count integer;
begin
 if auth.uid() is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if v_month<>date_trunc('month',now() at time zone 'Asia/Bangkok')::date then raise exception 'Only current month stock snapshot can be captured'; end if;
 if exists(select 1 from public.glur_monthly_stock_snapshots where shop_id=p_shop_id and snapshot_month=v_month) then
  raise exception 'Monthly stock snapshot already exists';
 end if;
 insert into public.glur_monthly_stock_snapshots(shop_id,snapshot_month,stock_id,stock_name,unit,quantity,cost_per_unit,captured_by)
 select p_shop_id,v_month,s.id,s.name,s.unit,s.quantity,s.cost_per_unit,auth.uid()
 from public.glur_stock s where s.shop_id=p_shop_id and s.is_active;
 get diagnostics v_count=row_count;
 return v_count;
end $function$


CREATE OR REPLACE FUNCTION public.glur_close_business_day(p_shop_id uuid, p_business_date date, p_note text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
 v_uid uuid:=auth.uid(); v_session integer; v_start timestamptz; v_end timestamptz:=now();
 v_id uuid; v_revenue numeric:=0; v_cogs numeric:=0; v_expenses numeric:=0;
 v_drinks numeric:=0; v_sales integer:=0; v_expense_count integer:=0;
begin
 if v_uid is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if p_business_date is null or p_business_date>(now() at time zone 'Asia/Bangkok')::date then raise exception 'Invalid business date'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text||':'||p_business_date::text||':closing',0));
 select coalesce(max(session_no),0)+1,coalesce(max(period_end),((p_business_date::timestamp+interval '3 hours') at time zone 'Asia/Bangkok'))
 into v_session,v_start from public.glur_daily_closings where shop_id=p_shop_id and business_date=p_business_date;
 select coalesce(sum(total_amount),0),coalesce(sum(total_cost),0),coalesce(sum(quantity_sold),0),count(*)
 into v_revenue,v_cogs,v_drinks,v_sales from public.glur_sales
 where shop_id=p_shop_id and coalesce(backdated_business_date,(sold_at at time zone 'Asia/Bangkok')::date)=p_business_date
 and sold_at>=v_start and sold_at<=v_end;
 select coalesce(sum(amount),0),count(*) into v_expenses,v_expense_count
 from public.glur_expenses where shop_id=p_shop_id and expense_date=p_business_date and cancelled_at is null
 and created_at>=v_start and created_at<=v_end;
 insert into public.glur_daily_closings(shop_id,business_date,session_no,period_start,period_end,revenue,cogs,gross_profit,expenses,profit_after_expenses,drinks_sold,sale_transactions,expense_transactions,note,closed_by,original_cogs)
 values(p_shop_id,p_business_date,v_session,v_start,v_end,v_revenue,v_cogs,v_revenue-v_cogs,v_expenses,v_revenue-v_cogs-v_expenses,v_drinks,v_sales,v_expense_count,p_note,v_uid,v_cogs)
 returning id into v_id;
 insert into public.glur_test_closing_stock_snapshots(shop_id,closing_id,stock_id,stock_name,unit,quantity,cost_per_unit)
 select p_shop_id,v_id,id,name,unit,quantity,cost_per_unit from public.glur_stock where shop_id=p_shop_id and is_active;
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION public.glur_daily_stock_reconciliation(p_shop_id uuid, p_from date, p_to date)
 RETURNS TABLE(stock_id uuid, opening_quantity numeric, used_quantity numeric, received_quantity numeric, adjusted_quantity numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_start timestamptz; v_end timestamptz;
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 if p_from is null or p_to is null or p_from>p_to or p_to-p_from>31 then raise exception 'Invalid date range'; end if;
 v_start:=(p_from::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 v_end:=((p_to+1)::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 return query
 with mov as (
  select m.stock_id,
   coalesce(sum(m.quantity_change) filter(where m.created_at>=v_start),0) future_net,
   coalesce(sum(-m.quantity_change) filter(where m.created_at>=v_start and m.created_at<v_end and m.movement_type='sale'),0) used,
   coalesce(sum(m.quantity_change) filter(where m.created_at>=v_start and m.created_at<v_end and m.movement_type='receipt'),0) received,
   coalesce(sum(m.quantity_change) filter(where m.created_at>=v_start and m.created_at<v_end and m.movement_type not in ('sale','receipt')),0) adjusted
  from public.glur_stock_movements m where m.shop_id=p_shop_id group by m.stock_id
 )
 select s.id,s.quantity-coalesce(m.future_net,0),coalesce(m.used,0),coalesce(m.received,0),coalesce(m.adjusted,0)
 from public.glur_stock s left join mov m on m.stock_id=s.id where s.shop_id=p_shop_id and s.is_active;
end $function$


CREATE OR REPLACE FUNCTION public.glur_monthly_report(p_shop_id uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_from date:=date_trunc('month',p_month)::date; v_to date:=(date_trunc('month',p_month)+interval '1 month - 1 day')::date;
 v_start timestamptz; v_end timestamptz; v_out jsonb;
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 if p_month is null then raise exception 'Month required'; end if;
 v_start:=(v_from::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 v_end:=((v_to+1)::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 with sales as (
  select s.*,case when s.is_backdated and s.backdated_business_date is not null then s.backdated_business_date
   else ((s.sold_at at time zone 'Asia/Bangkok')-interval '3 hours')::date end business_day
  from public.glur_sales s where s.shop_id=p_shop_id
   and ((s.is_backdated and s.backdated_business_date between v_from and v_to)
    or (not coalesce(s.is_backdated,false) and s.sold_at>=v_start and s.sold_at<v_end))
 ), summary as (
  select coalesce(sum(total_amount),0) revenue,coalesce(sum(total_cost),0) cogs,
   coalesce(sum(quantity_sold),0) drinks,count(*) transactions from sales
 ), expenses as (
  select coalesce(sum(amount),0) amount,count(*) n from public.glur_expenses
  where shop_id=p_shop_id and expense_date between v_from and v_to and cancelled_at is null
 ), menus as (
  select coalesce(jsonb_agg(jsonb_build_object('menu_name',menu_name,'drinks',drinks,'transactions',transactions,'revenue',revenue,'cost',cost) order by drinks desc),'[]'::jsonb) data
  from (select coalesce(recipe_name,'รายการขาย') menu_name,sum(quantity_sold) drinks,count(*) transactions,sum(total_amount) revenue,sum(total_cost) cost from sales group by 1) x
 ), ingredients as (
  select coalesce(jsonb_agg(jsonb_build_object('stock_name',s.name,'unit',s.unit,'used_quantity',x.used_quantity,'ingredient_cost',x.ingredient_cost,'sale_transactions',x.sale_transactions) order by s.name),'[]'::jsonb) data
  from (select si.stock_id,sum(si.quantity_used) used_quantity,sum(si.quantity_used*si.cost_per_unit) ingredient_cost,count(distinct si.sale_id) sale_transactions
        from public.glur_sale_ingredients si join sales sa on sa.id=si.sale_id where si.shop_id=p_shop_id group by si.stock_id) x
  join public.glur_stock s on s.shop_id=p_shop_id and s.id=x.stock_id
 ), stock as (
  select coalesce(jsonb_agg(jsonb_build_object('stock_id',s.id,'stock_name',s.name,'unit',s.unit,'current_quantity',s.quantity,
    'received_quantity',coalesce(m.received,0),'sold_usage_quantity',coalesce(m.sold,0),'waste_quantity',coalesce(m.waste,0),'adjusted_quantity',coalesce(m.adjusted,0)) order by s.name),'[]'::jsonb) data
  from public.glur_stock s left join lateral (
   select sum(quantity_change) filter(where movement_type='receipt') received,
    -sum(quantity_change) filter(where movement_type='sale') sold,
    -sum(quantity_change) filter(where movement_type='waste') waste,
    sum(quantity_change) filter(where movement_type not in ('receipt','sale','waste')) adjusted
   from public.glur_stock_movements m where m.shop_id=p_shop_id and m.stock_id=s.id and m.created_at>=v_start and m.created_at<v_end
  ) m on true where s.shop_id=p_shop_id and s.is_active
 ), receipts as (
  select coalesce(jsonb_agg(jsonb_build_object('received_at',r.received_at,'stock_name',s.name,'quantity',r.quantity,'unit',s.unit,'unit_cost',r.unit_cost,'total_cost',r.total_cost,'supplier_name',r.supplier_name) order by r.received_at),'[]'::jsonb) data
  from public.glur_stock_receipts r join public.glur_stock s on s.shop_id=r.shop_id and s.id=r.stock_id
  where r.shop_id=p_shop_id and r.received_at>=v_start and r.received_at<v_end
 )
 select jsonb_build_object('month',to_char(v_from,'YYYY-MM'),'business_start',v_start,'business_end',v_end,
  'summary',(select to_jsonb(s)||jsonb_build_object('expenses',e.amount,'expense_transactions',e.n) from summary s cross join expenses e),
  'menus',(select data from menus),'ingredients',(select data from ingredients),'stock',(select data from stock),
  'receipts',(select data from receipts),'stock_note','ยอดคงเหลือปัจจุบันไม่ใช่ยอดสต๊อก ณ วันสิ้นเดือน; ยอดยกมาต้องอาศัย Snapshot ที่ยืนยันได้')
 into v_out;
 return v_out;
end $function$


CREATE OR REPLACE FUNCTION public.glur_monthly_stock_summary(p_shop_id uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_from date:=date_trunc('month',p_month)::date; v_to date:=(date_trunc('month',p_month)+interval '1 month - 1 day')::date;
 v_start timestamptz; v_end timestamptz; v_now timestamptz:=now(); v_items jsonb; v_count integer; v_neg integer;
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 if p_month is null then raise exception 'Month required'; end if;
 v_start:=(v_from::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 v_end:=((v_to+1)::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 with movement as (
  select m.stock_id,
   coalesce(sum(case when m.movement_type='receipt' then m.quantity_change else 0 end),0) received,
   coalesce(sum(case when m.movement_type='sale' then -m.quantity_change else 0 end),0) used,
   coalesce(sum(case when m.movement_type not in ('receipt','sale') then m.quantity_change else 0 end),0) adjusted,
   coalesce(sum(m.quantity_change) filter(where m.created_at>=v_end),0) future_net,
   count(*) filter(where m.quantity_after<0) negative_events
  from public.glur_stock_movements m where m.shop_id=p_shop_id group by m.stock_id
 ), rows as (
  select s.id,s.name,s.unit,s.quantity current_qty,s.cost_per_unit,
   coalesce(m.received,0) received,coalesce(m.used,0) used,coalesce(m.adjusted,0) adjusted,
   s.quantity-coalesce(m.future_net,0) closing,
   s.quantity-coalesce(m.future_net,0)-coalesce(m.received,0)+coalesce(m.used,0)-coalesce(m.adjusted,0) opening,
   coalesce(m.negative_events,0) negative_events
  from public.glur_stock s left join movement m on m.stock_id=s.id
  where s.shop_id=p_shop_id and s.is_active
 )
 select count(*),count(*) filter(where negative_events>0),
  coalesce(jsonb_agg(jsonb_build_object('stock_id',id,'name',name,'unit',unit,'opening',opening,'received',received,'used',used,'adjusted',adjusted,'closing',closing,'cost_per_unit',cost_per_unit) order by name),'[]'::jsonb)
 into v_count,v_neg,v_items from rows;
 return jsonb_build_object('from',v_from,'to',v_to,'stock_count',v_count,'rollover_errors',0,'negative_stock_count',v_neg,'items',v_items);
end $function$


CREATE OR REPLACE FUNCTION public.glur_profit_report(p_shop_id uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_start timestamptz; v_end timestamptz; v_out jsonb;
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 if p_from is null or p_to is null or p_from>p_to or p_to-p_from>370 then raise exception 'Invalid report date range'; end if;
 v_start:=(p_from::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 v_end:=((p_to+1)::timestamp+interval '3 hours') at time zone 'Asia/Bangkok';
 with sales as (
  select s.*,case when s.is_backdated and s.backdated_business_date is not null then s.backdated_business_date
    else ((s.sold_at at time zone 'Asia/Bangkok')-interval '3 hours')::date end business_day
  from public.glur_sales s where s.shop_id=p_shop_id
   and ((s.is_backdated and s.backdated_business_date between p_from and p_to)
    or (not coalesce(s.is_backdated,false) and s.sold_at>=v_start and s.sold_at<v_end))
 ), expense as (
  select coalesce(sum(e.amount),0) amount,count(*) n from public.glur_expenses e
  where e.shop_id=p_shop_id and e.expense_date between p_from and p_to and e.cancelled_at is null
 ), summary as (
  select coalesce(sum(total_amount),0) revenue,coalesce(sum(total_cost),0) cogs,
   coalesce(sum(quantity_sold),0) qty,count(*) transactions from sales
 ), menus as (
  select coalesce(jsonb_agg(jsonb_build_object('name',name,'qty',qty,'revenue',revenue,'cogs',cogs) order by qty desc),'[]'::jsonb) data
  from (select coalesce(recipe_name,'รายการขาย') name,sum(quantity_sold) qty,sum(total_amount) revenue,sum(total_cost) cogs from sales group by 1) x
 ), days as (
  select coalesce(jsonb_agg(jsonb_build_object('date',business_day,'revenue',revenue,'cogs',cogs,'qty',qty) order by business_day),'[]'::jsonb) data
  from (select business_day,sum(total_amount) revenue,sum(total_cost) cogs,sum(quantity_sold) qty from sales group by business_day) x
 )
 select jsonb_build_object(
  'summary',(select to_jsonb(s)||jsonb_build_object('expenses',e.amount,'expense_transactions',e.n) from summary s cross join expense e),
  'menus',(select data from menus),'days',(select data from days),
  'from',p_from,'to',p_to
 ) into v_out;
 return v_out;
end $function$


CREATE OR REPLACE FUNCTION public.glur_read_monthly_stock(p_shop_id uuid, p_month date)
 RETURNS TABLE(stock_id uuid, stock_name text, unit text, quantity numeric, cost_per_unit numeric, captured_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 return query select s.stock_id,s.stock_name,s.unit,s.quantity,s.cost_per_unit,s.captured_at
 from public.glur_monthly_stock_snapshots s
 where s.shop_id=p_shop_id and s.snapshot_month=date_trunc('month',p_month)::date
 order by s.stock_name;
end $function$


CREATE OR REPLACE FUNCTION public.glur_reconcile_daily_closing(p_shop_id uuid, p_closing_id uuid, p_apply boolean DEFAULT false, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_close public.glur_daily_closings%rowtype;
 v_revenue numeric;v_cogs numeric;v_expenses numeric;v_qty numeric;v_sales integer;v_exp_count integer;
 v_after jsonb;v_before jsonb;
begin
 if v_uid is null or not public.glur_is_developer(p_shop_id) then raise exception 'Developer access required'; end if;
 select * into v_close from public.glur_daily_closings where id=p_closing_id and shop_id=p_shop_id for update;
 if not found then raise exception 'Closing not found'; end if;
 select coalesce(sum(total_amount),0),coalesce(sum(total_cost),0),coalesce(sum(quantity_sold),0),count(*)
 into v_revenue,v_cogs,v_qty,v_sales
 from public.glur_sales where shop_id=p_shop_id
 and ((is_backdated and backdated_business_date=v_close.business_date)
  or (not coalesce(is_backdated,false) and sold_at>=v_close.period_start and sold_at<=v_close.period_end));
 select coalesce(sum(amount),0),count(*) into v_expenses,v_exp_count
 from public.glur_expenses where shop_id=p_shop_id and expense_date=v_close.business_date and cancelled_at is null;
 v_before:=jsonb_build_object('revenue',v_close.revenue,'cogs',v_close.cogs,'expenses',v_close.expenses,'drinks_sold',v_close.drinks_sold,'sale_transactions',v_close.sale_transactions);
 v_after:=jsonb_build_object('revenue',v_revenue,'cogs',v_cogs,'expenses',v_expenses,'drinks_sold',v_qty,'sale_transactions',v_sales,'expense_transactions',v_exp_count);
 if coalesce(p_apply,false) then
  if length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Reason required to apply reconciliation'; end if;
  update public.glur_daily_closings set revenue=v_revenue,cogs=v_cogs,gross_profit=v_revenue-v_cogs,expenses=v_expenses,
   profit_after_expenses=v_revenue-v_cogs-v_expenses,drinks_sold=v_qty,sale_transactions=v_sales,expense_transactions=v_exp_count,
   cost_revised_at=now(),cost_revision_note=btrim(p_reason)
  where id=p_closing_id and shop_id=p_shop_id;
  insert into public.glur_activity_audit(shop_id,actor_user_id,action,entity_table,entity_id,details)
  values(p_shop_id,v_uid,'daily_closing_reconciled','glur_daily_closings',p_closing_id::text,jsonb_build_object('before',v_before,'after',v_after,'reason',p_reason));
 end if;
 return jsonb_build_object('before',v_before,'after',v_after,'applied',coalesce(p_apply,false));
end $function$


CREATE OR REPLACE FUNCTION public.glur_record_backdated_sale(p_shop_id uuid, p_recipe_id uuid, p_quantity integer, p_note text, p_business_date date, p_request_key uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_uid uuid:=auth.uid(); v_price numeric; v_sale uuid; v_ts timestamptz;
begin
 if v_uid is null or not public.glur_is_shop_manager(p_shop_id) then raise exception 'Manager permission required'; end if;
 if p_business_date is null or p_business_date>(now() at time zone 'Asia/Bangkok')::date then raise exception 'Invalid business date'; end if;
 if p_request_key is null or p_quantity is null or p_quantity<=0 then raise exception 'Invalid backdated sale'; end if;
 select selling_price into v_price from public.glur_recipes where shop_id=p_shop_id and id=p_recipe_id and is_active;
 if v_price is null then raise exception 'Recipe not found'; end if;
 v_sale:=public.glur_record_sale_priced(p_shop_id,p_recipe_id,p_quantity,p_note,p_request_key,'normal',v_price);
 v_ts:=(p_business_date::timestamp+interval '12 hours') at time zone 'Asia/Bangkok';
 update public.glur_sales set sold_at=v_ts,is_backdated=true,backdated_business_date=p_business_date
 where id=v_sale and shop_id=p_shop_id;
 return v_sale;
end $function$


CREATE OR REPLACE FUNCTION public.glur_stock_actor_names(p_shop_id uuid)
 RETURNS TABLE(user_id uuid, display_name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if auth.uid() is null or not public.glur_is_shop_member(p_shop_id) then raise exception 'Not authorized'; end if;
 return query
 select m.user_id,coalesce(nullif(btrim(ep.display_name),''),nullif(btrim(ep.username),''),nullif(btrim(u.username),''),'พนักงาน')::text
 from public.glur_members m
 left join public.glur_employee_profiles ep on ep.shop_id=m.shop_id and ep.user_id=m.user_id and ep.is_active
 left join public.glur_usernames u on u.user_id=m.user_id
 where m.shop_id=p_shop_id;
end $function$


revoke all on function public.glur_close_business_day(uuid,date,text) from public,anon;
grant execute on function public.glur_close_business_day(uuid,date,text) to authenticated;
revoke all on function public.glur_profit_report(uuid,date,date) from public,anon;
grant execute on function public.glur_profit_report(uuid,date,date) to authenticated;
revoke all on function public.glur_monthly_stock_summary(uuid,date) from public,anon;
grant execute on function public.glur_monthly_stock_summary(uuid,date) to authenticated;
revoke all on function public.glur_monthly_report(uuid,date) from public,anon;
grant execute on function public.glur_monthly_report(uuid,date) to authenticated;
revoke all on function public.glur_daily_stock_reconciliation(uuid,date,date) from public,anon;
grant execute on function public.glur_daily_stock_reconciliation(uuid,date,date) to authenticated;
revoke all on function public.glur_capture_monthly_stock(uuid,date) from public,anon;
grant execute on function public.glur_capture_monthly_stock(uuid,date) to authenticated;
revoke all on function public.glur_read_monthly_stock(uuid,date) from public,anon;
grant execute on function public.glur_read_monthly_stock(uuid,date) to authenticated;
revoke all on function public.glur_record_backdated_sale(uuid,uuid,integer,text,date,uuid) from public,anon;
grant execute on function public.glur_record_backdated_sale(uuid,uuid,integer,text,date,uuid) to authenticated;
revoke all on function public.glur_stock_actor_names(uuid) from public,anon;
grant execute on function public.glur_stock_actor_names(uuid) to authenticated;
revoke all on function public.glur_reconcile_daily_closing(uuid,uuid,boolean,text) from public,anon;
grant execute on function public.glur_reconcile_daily_closing(uuid,uuid,boolean,text) to authenticated;
