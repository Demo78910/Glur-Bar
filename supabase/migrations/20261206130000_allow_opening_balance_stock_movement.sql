-- GLUR.BAR Staging migration
-- Adds the opening-balance movement type required by glur_create_stock_item.
-- Applied only to GLUR-BAR-STAGING (kjgbhvdisgroxoypqytm) on 2026-12-06.
-- Do not apply this migration to Production without a separate reviewed release.

alter table public.glur_stock_movements
  drop constraint if exists glur_stock_movements_movement_type_check;

alter table public.glur_stock_movements
  add constraint glur_stock_movements_movement_type_check
  check (
    movement_type = any (
      array[
        'receipt'::text,
        'sale'::text,
        'sale_adjustment'::text,
        'manual_adjustment'::text,
        'waste'::text,
        'count'::text,
        'prebatch'::text,
        'opening_balance'::text
      ]
    )
  );
