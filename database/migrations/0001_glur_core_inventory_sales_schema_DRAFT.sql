-- GLUR.BAR core schema foundation (review before apply)
-- Reconstructed from the current frontend contract. This is a first-phase baseline,
-- not a production migration. Apply only after reviewing authorization and RPC parity.
begin;

create extension if not exists pgcrypto;

create table if not exists public.glur_members (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'staff' check (role in ('owner','manager','staff')),
  created_at timestamptz not null default now(),
  unique (shop_id,user_id),
  unique (shop_id,id)
);

create table if not exists public.glur_stock (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  name text not null check (length(btrim(name)) between 1 and 160),
  unit text not null check (length(btrim(unit)) between 1 and 40),
  quantity numeric(14,4) not null default 0 check (quantity >= 0),
  cost_per_unit numeric(14,6) not null default 0 check (cost_per_unit >= 0),
  min_quantity numeric(14,4) not null default 0 check (min_quantity >= 0),
  category text not null default '',
  subcategory text not null default '',
  estimated_cost numeric(14,2),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id,id)
);
create index if not exists glur_stock_shop_name_idx on public.glur_stock(shop_id,lower(name));

create table if not exists public.glur_recipes (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  name text not null check (length(btrim(name)) between 1 and 160),
  selling_price numeric(14,2) not null default 0 check (selling_price >= 0),
  category text not null default 'signature',
  description text not null default '',
  method text not null default '',
  technique text not null default '',
  glassware text not null default '',
  garnish text not null default '',
  notes text not null default '',
  image_path text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id,id)
);
create index if not exists glur_recipes_shop_created_idx on public.glur_recipes(shop_id,created_at desc);

create table if not exists public.glur_recipe_ingredients (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  recipe_id uuid not null,
  stock_id uuid not null,
  quantity numeric(14,4) not null check (quantity > 0),
  display_unit text,
  display_quantity numeric(14,4),
  conversion_factor numeric(14,6),
  created_at timestamptz not null default now(),
  foreign key (shop_id,recipe_id) references public.glur_recipes(shop_id,id) on delete cascade,
  foreign key (shop_id,stock_id) references public.glur_stock(shop_id,id) on delete restrict,
  unique (shop_id,recipe_id,stock_id)
);
create index if not exists glur_recipe_ingredients_stock_idx on public.glur_recipe_ingredients(shop_id,stock_id);

create table if not exists public.glur_recipe_nonstock_ingredients (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  recipe_id uuid not null,
  name text not null,
  quantity numeric(14,4) not null check (quantity > 0),
  unit text not null,
  purchase_price numeric(14,2),
  package_size numeric(14,4),
  created_at timestamptz not null default now(),
  foreign key (shop_id,recipe_id) references public.glur_recipes(shop_id,id) on delete cascade
);

create table if not exists public.glur_cost_history (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  stock_id uuid not null,
  effective_on date not null default (now() at time zone 'Asia/Bangkok')::date,
  cost_per_unit numeric(14,6) not null check (cost_per_unit >= 0),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  foreign key (shop_id,stock_id) references public.glur_stock(shop_id,id) on delete cascade
);
create index if not exists glur_cost_history_effective_idx on public.glur_cost_history(shop_id,stock_id,effective_on desc,created_at desc);

create table if not exists public.glur_cost_catalog (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  name text not null,
  unit text not null,
  purchase_price numeric(14,2) not null default 0 check (purchase_price >= 0),
  package_size numeric(14,4) not null default 1 check (package_size > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shop_id,id)
);
create unique index if not exists glur_cost_catalog_name_unit_idx on public.glur_cost_catalog(shop_id,lower(btrim(name)),lower(btrim(unit)));

create table if not exists public.glur_cost_catalog_history (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  catalog_id uuid not null,
  effective_date date not null default (now() at time zone 'Asia/Bangkok')::date,
  purchase_price numeric(14,2) not null check (purchase_price >= 0),
  package_size numeric(14,4) not null check (package_size > 0),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  foreign key (shop_id,catalog_id) references public.glur_cost_catalog(shop_id,id) on delete cascade
);
create index if not exists glur_cost_catalog_history_effective_idx on public.glur_cost_catalog_history(shop_id,catalog_id,effective_date desc,created_at desc);

create table if not exists public.glur_stock_receipts (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  stock_id uuid not null,
  quantity numeric(14,4) not null check (quantity > 0),
  unit_cost numeric(14,6) not null default 0 check (unit_cost >= 0),
  total_cost numeric(14,2) generated always as (round(quantity * unit_cost,2)) stored,
  supplier_name text,
  note text,
  received_by uuid references auth.users(id),
  received_at timestamptz not null default now(),
  foreign key (shop_id,stock_id) references public.glur_stock(shop_id,id) on delete restrict
);
create index if not exists glur_stock_receipts_shop_date_idx on public.glur_stock_receipts(shop_id,received_at desc);

create table if not exists public.glur_stock_movements (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  stock_id uuid not null,
  movement_type text not null check (movement_type in ('receipt','sale','sale_adjustment','manual_adjustment','waste','count','prebatch')),
  quantity_before numeric(14,4) not null,
  quantity_change numeric(14,4) not null,
  quantity_after numeric(14,4) not null check (quantity_after >= 0),
  cost_per_unit_snapshot numeric(14,6) not null default 0,
  reason text not null default '',
  reference_id uuid,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  foreign key (shop_id,stock_id) references public.glur_stock(shop_id,id) on delete restrict
);
create index if not exists glur_stock_movements_shop_stock_date_idx on public.glur_stock_movements(shop_id,stock_id,created_at desc);

create table if not exists public.glur_sales (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  sold_by uuid references auth.users(id),
  recipe_id uuid,
  recipe_name text not null,
  quantity_sold integer not null check (quantity_sold > 0),
  unit_price numeric(14,2) not null check (unit_price >= 0),
  total_amount numeric(14,2) not null check (total_amount >= 0),
  total_cost numeric(14,2) not null default 0 check (total_cost >= 0),
  note text,
  nonstock_snapshot jsonb not null default '[]'::jsonb,
  sold_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  is_backdated boolean not null default false,
  backdated_business_date date,
  request_key uuid,
  unique (shop_id,id),
  foreign key (shop_id,recipe_id) references public.glur_recipes(shop_id,id) on delete restrict
);
create unique index if not exists glur_sales_request_key_idx on public.glur_sales(shop_id,request_key) where request_key is not null;
create index if not exists glur_sales_shop_sold_at_idx on public.glur_sales(shop_id,sold_at desc);

create table if not exists public.glur_sale_ingredients (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  sale_id uuid not null,
  stock_id uuid not null,
  foreign key (shop_id,sale_id) references public.glur_sales(shop_id,id) on delete cascade,
  foreign key (shop_id,stock_id) references public.glur_stock(shop_id,id) on delete restrict,
  quantity_used numeric(14,4) not null check (quantity_used > 0),
  cost_per_unit numeric(14,6) not null default 0 check (cost_per_unit >= 0),
  created_at timestamptz not null default now()
);
create index if not exists glur_sale_ingredients_sale_idx on public.glur_sale_ingredients(shop_id,sale_id);

create table if not exists public.glur_sale_adjustments (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null,
  sale_id uuid not null,
  stock_id uuid not null,
  foreign key (shop_id,sale_id) references public.glur_sales(shop_id,id) on delete cascade,
  foreign key (shop_id,stock_id) references public.glur_stock(shop_id,id) on delete restrict,
  quantity_before numeric(14,4) not null,
  quantity_after numeric(14,4) not null,
  reason text not null,
  adjusted_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

-- RLS membership helpers are SECURITY DEFINER to avoid recursive member-table policies.
create or replace function public.glur_is_shop_member(p_shop_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select exists(select 1 from public.glur_members m where m.shop_id=p_shop_id and m.user_id=auth.uid());
$$;
create or replace function public.glur_is_shop_manager(p_shop_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select exists(select 1 from public.glur_members m where m.shop_id=p_shop_id and m.user_id=auth.uid() and m.role in ('owner','manager'));
$$;
revoke all on function public.glur_is_shop_member(uuid) from public,anon;
revoke all on function public.glur_is_shop_manager(uuid) from public,anon;
grant execute on function public.glur_is_shop_member(uuid),public.glur_is_shop_manager(uuid) to authenticated;

alter table public.glur_members enable row level security;
create policy glur_members_self_read on public.glur_members for select to authenticated using (user_id=auth.uid());
alter table public.glur_stock enable row level security;
create policy glur_stock_member_read on public.glur_stock for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_stock_manager_write on public.glur_stock for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_recipes enable row level security;
create policy glur_recipes_member_read on public.glur_recipes for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_recipes_manager_write on public.glur_recipes for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_recipe_ingredients enable row level security;
create policy glur_recipe_ingredients_member_read on public.glur_recipe_ingredients for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_recipe_ingredients_manager_write on public.glur_recipe_ingredients for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_recipe_nonstock_ingredients enable row level security;
create policy glur_recipe_nonstock_member_read on public.glur_recipe_nonstock_ingredients for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_recipe_nonstock_manager_write on public.glur_recipe_nonstock_ingredients for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_cost_history enable row level security;
create policy glur_cost_history_member_read on public.glur_cost_history for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_cost_history_manager_write on public.glur_cost_history for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_cost_catalog enable row level security;
create policy glur_cost_catalog_member_read on public.glur_cost_catalog for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_cost_catalog_manager_write on public.glur_cost_catalog for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_cost_catalog_history enable row level security;
create policy glur_cost_catalog_history_member_read on public.glur_cost_catalog_history for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_cost_catalog_history_manager_write on public.glur_cost_catalog_history for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_stock_receipts enable row level security;
create policy glur_stock_receipts_member_read on public.glur_stock_receipts for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_stock_receipts_manager_write on public.glur_stock_receipts for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_stock_movements enable row level security;
create policy glur_stock_movements_member_read on public.glur_stock_movements for select to authenticated using (public.glur_is_shop_member(shop_id));
create policy glur_stock_movements_manager_write on public.glur_stock_movements for all to authenticated using (public.glur_is_shop_manager(shop_id)) with check (public.glur_is_shop_manager(shop_id));
alter table public.glur_sales enable row level security;
create policy glur_sales_member_read on public.glur_sales for select to authenticated using (public.glur_is_shop_member(shop_id));
alter table public.glur_sale_ingredients enable row level security;
create policy glur_sale_ingredients_member_read on public.glur_sale_ingredients for select to authenticated using (public.glur_is_shop_member(shop_id));
alter table public.glur_sale_adjustments enable row level security;
create policy glur_sale_adjustments_manager_read on public.glur_sale_adjustments for select to authenticated using (public.glur_is_shop_manager(shop_id));

grant select,insert,update,delete on public.glur_stock,public.glur_recipes,public.glur_recipe_ingredients,public.glur_recipe_nonstock_ingredients,public.glur_cost_catalog,public.glur_cost_catalog_history,public.glur_stock_receipts,public.glur_stock_movements to authenticated;
grant select on public.glur_members,public.glur_cost_history,public.glur_sales,public.glur_sale_ingredients,public.glur_sale_adjustments to authenticated;

commit;
