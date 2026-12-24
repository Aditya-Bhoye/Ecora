-- DIY & ideas videos: YouTube videos the admin picks (upcycling, care, recipes, "make it yourself"),
-- linked to a category and/or specific products so they can show on Home, the Ideas page and product pages.

create table if not exists public.diy_videos (
  id          uuid primary key default gen_random_uuid(),
  youtube_id  text not null check (youtube_id ~ '^[A-Za-z0-9_-]{11}$'),
  title       text not null check (length(trim(title)) between 3 and 120),
  description text not null default '',
  category_id uuid references public.categories(id) on delete set null,
  product_ids uuid[] not null default '{}',
  active      boolean not null default true,
  sort        int not null default 0,
  created_at  timestamptz not null default now()
);
alter table public.diy_videos enable row level security;
create index if not exists diy_videos_category_idx on public.diy_videos (category_id) where active;
create index if not exists diy_videos_products_idx on public.diy_videos using gin (product_ids);

/** A video with its category and the approved products it uses ("shop the materials"). */
create or replace function public._video_json(v public.diy_videos) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    '_id', v.id, 'youtubeId', v.youtube_id, 'title', v.title, 'description', v.description,
    'active', v.active, 'sort', v.sort, 'createdAt', v.created_at,
    'category', (select jsonb_build_object('_id', c.id, 'name', c.name, 'slug', c.slug) from categories c where c.id = v.category_id),
    'products', coalesce((select jsonb_agg(public._product_json(p) order by array_position(v.product_ids, p.id))
                          from products p where p.id = any(v.product_ids) and p.status = 'approved'), '[]'::jsonb))
$$;

/**
 * Active videos, newest picks first. With p_product, videos made for that product come first, then
 * ones for its category. p_category accepts a slug or an id.
 */
create or replace function public.list_videos(p_category text default null, p_product uuid default null, p_limit int default 30)
returns jsonb language sql stable security definer set search_path = public as $$
  with prod as (select category_id from products where id = p_product),
       cat as (select id from categories where p_category is not null and (slug = p_category or id::text = p_category))
  select jsonb_build_object('videos', coalesce(jsonb_agg(public._video_json(v.d) order by v.rank, (v.d).sort desc, (v.d).created_at desc), '[]'::jsonb))
  from (
    -- Keep the whole row as one column so it can be passed on as a diy_videos value
    select d, case when p_product is not null and p_product = any(d.product_ids) then 0 else 1 end as rank
    from diy_videos d
    where d.active
      and (p_category is null or d.category_id in (select id from cat))
      and (p_product is null or p_product = any(d.product_ids) or d.category_id = (select category_id from prod))
    order by rank, d.sort desc, d.created_at desc
    limit least(greatest(coalesce(p_limit, 30), 1), 60)
  ) v
$$;

-- ---------- admin ----------
create or replace function public.admin_videos() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object('videos', coalesce(
    (select jsonb_agg(public._video_json(v) order by v.sort desc, v.created_at desc) from diy_videos v), '[]'::jsonb));
end $$;

/** Creates (p_id null) or updates a video. */
create or replace function public.admin_save_video(
  p_id uuid, p_youtube_id text, p_title text, p_description text default '', p_category uuid default null,
  p_product_ids uuid[] default '{}', p_active boolean default true, p_sort int default 0)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v diy_videos;
begin
  perform public._require_admin();
  if p_youtube_id is null or p_youtube_id !~ '^[A-Za-z0-9_-]{11}$' then raise exception 'That is not a valid YouTube video'; end if;
  if length(trim(coalesce(p_title, ''))) < 3 then raise exception 'Give the video a title'; end if;
  if p_id is null then
    insert into diy_videos (youtube_id, title, description, category_id, product_ids, active, sort)
    values (p_youtube_id, trim(p_title), coalesce(trim(p_description), ''), p_category, coalesce(p_product_ids, '{}'), coalesce(p_active, true), coalesce(p_sort, 0))
    returning * into v;
  else
    update diy_videos set youtube_id = p_youtube_id, title = trim(p_title), description = coalesce(trim(p_description), ''),
      category_id = p_category, product_ids = coalesce(p_product_ids, '{}'), active = coalesce(p_active, true), sort = coalesce(p_sort, 0)
    where id = p_id returning * into v;
    if v.id is null then raise exception 'Video not found'; end if;
  end if;
  return jsonb_build_object('video', public._video_json(v));
end $$;

create or replace function public.admin_delete_video(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  delete from diy_videos where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- New functions are callable by PUBLIC by default; open only what the app needs
revoke execute on function public._video_json(public.diy_videos) from public, anon, authenticated;
revoke execute on function public.list_videos(text, uuid, int), public.admin_videos(),
  public.admin_save_video(uuid, text, text, text, uuid, uuid[], boolean, int), public.admin_delete_video(uuid) from public, anon;
grant execute on function public.list_videos(text, uuid, int) to anon, authenticated;
grant execute on function public.admin_videos(), public.admin_save_video(uuid, text, text, text, uuid, uuid[], boolean, int),
  public.admin_delete_video(uuid) to authenticated;
