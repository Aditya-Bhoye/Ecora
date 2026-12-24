-- Personal picks: what the buyer's bag and wishlist say about their taste, and products that match it.
-- Signals are only the buyer's own cart and wishlist plus real co-purchases; nothing is tracked beyond that.

/**
 * The caller's taste profile and up to p_limit products that fit it.
 * Seeds: cart items (weight 3) and wishlist items (weight 2). A candidate scores
 *   + the weight of its category among the seeds
 *   + 2 per material word it shares with the seeds (e.g. "bamboo", "coconut")
 *   + 3 per order in which it was bought together with a seed
 *   + 1 when its price is within 0.6x to 1.6x of the seeds' median price
 * and eco score breaks ties. Seeds themselves are never picked.
 */
create or replace function public.my_picks(p_limit int default 12) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  me profiles := public._me();
  stop text[] := array['and', 'with', 'the', 'for', 'from', 'natural', 'organic', 'pure', 'made', 'food', 'grade', 'free', 'based'];
  result jsonb;
begin
  with seeds as (
    select product_id, max(w) as w from (
      select product_id, 3 as w from cart_items where user_id = me.id
      union all
      select product_id, 2 from wishlist_items where user_id = me.id
    ) s group by product_id
  ),
  sp as (select p.id, p.category_id, p.materials, p.price, s.w from seeds s join products p on p.id = s.product_id),
  cats as (select category_id, sum(w)::numeric as weight from sp group by category_id),
  words as (
    select distinct t as word
    from sp, regexp_split_to_table(lower(sp.materials), '[^a-z]+') t
    where length(t) >= 3 and t <> all(stop)
  ),
  band as (select percentile_cont(0.5) within group (order by price) as med from sp),
  together as (
    select b.product_id, count(*) as n
    from order_items a join order_items b on b.order_id = a.order_id and b.product_id <> a.product_id
    where a.product_id in (select product_id from seeds) and b.product_id is not null
    group by b.product_id
  ),
  cand as (
    select p,
      coalesce(c.weight, 0)
      + 2 * (select count(*) from words w where w.word = any(regexp_split_to_array(lower(p.materials), '[^a-z]+')))
      + 3 * coalesce(t.n, 0)
      + case when band.med is not null and p.price between band.med * 0.6 and band.med * 1.6 then 1 else 0 end as score,
      p.eco_score
    from products p
    left join cats c on c.category_id = p.category_id
    left join together t on t.product_id = p.id
    cross join band
    where p.status = 'approved' and p.stock > 0 and p.id not in (select product_id from seeds)
  ),
  top as (
    select p, score, eco_score from cand where score > 0
    order by score desc, eco_score desc
    limit least(greatest(coalesce(p_limit, 12), 1), 30)
  )
  select jsonb_build_object(
    'profile', jsonb_build_object(
      'categories', coalesce((select jsonb_agg(jsonb_build_object('id', category_id, 'weight', weight)) from cats), '[]'::jsonb),
      'materials', coalesce((select jsonb_agg(word order by word) from words), '[]'::jsonb),
      'priceLow', (select round((med * 0.6)::numeric, 2) from band),
      'priceHigh', (select round((med * 1.6)::numeric, 2) from band)),
    'products', coalesce((select jsonb_agg(public._product_json(top.p) order by top.score desc, top.eco_score desc) from top), '[]'::jsonb))
  into result;
  return result;
end $$;

revoke execute on function public.my_picks(int) from public, anon;
grant execute on function public.my_picks(int) to authenticated;
