-- Wishlist ("♡") per user.
create table if not exists public.wishlist_items (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, product_id)
);
alter table public.wishlist_items enable row level security;

-- Saved products, newest first (only ones still on sale)
create or replace function public.get_wishlist() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object('products', coalesce((
    select jsonb_agg(public._product_json(p) order by w.created_at desc)
    from wishlist_items w join products p on p.id = w.product_id
    where w.user_id = me.id and p.status = 'approved'), '[]'::jsonb));
end $$;

-- Just the ids, so every heart in the app can show its state
create or replace function public.wishlist_ids() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object('ids', coalesce((select jsonb_agg(product_id) from wishlist_items where user_id = me.id), '[]'::jsonb));
end $$;

create or replace function public.wishlist_toggle(p_product_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  added boolean;
begin
  delete from wishlist_items where user_id = me.id and product_id = p_product_id;
  added := not found;
  if added then
    if not exists (select 1 from products where id = p_product_id and status = 'approved') then
      raise exception 'Product not available';
    end if;
    insert into wishlist_items (user_id, product_id) values (me.id, p_product_id);
  end if;
  return jsonb_build_object('wishlisted', added) || public.wishlist_ids();
end $$;

revoke execute on function public.get_wishlist(), public.wishlist_ids(), public.wishlist_toggle(uuid) from public, anon;
grant execute on function public.get_wishlist(), public.wishlist_ids(), public.wishlist_toggle(uuid) to authenticated;
