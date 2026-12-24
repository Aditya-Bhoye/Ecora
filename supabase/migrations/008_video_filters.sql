-- DIY videos get a type (make it yourself / reuse / care) and material tags (bamboo, clay, coconut…),
-- so the DIY tab can filter videos and mix in products made of the same material.

alter table public.diy_videos add column if not exists kind text not null default 'make';
alter table public.diy_videos drop constraint if exists diy_videos_kind_check;
alter table public.diy_videos add constraint diy_videos_kind_check check (kind in ('make', 'reuse', 'care'));
alter table public.diy_videos add column if not exists tags text[] not null default '{}';
create index if not exists diy_videos_tags_idx on public.diy_videos using gin (tags);

create or replace function public._video_json(v public.diy_videos) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    '_id', v.id, 'youtubeId', v.youtube_id, 'title', v.title, 'description', v.description,
    'kind', v.kind, 'tags', to_jsonb(v.tags),
    'active', v.active, 'sort', v.sort, 'createdAt', v.created_at,
    'category', (select jsonb_build_object('_id', c.id, 'name', c.name, 'slug', c.slug) from categories c where c.id = v.category_id),
    'products', coalesce((select jsonb_agg(public._product_json(p) order by array_position(v.product_ids, p.id))
                          from products p where p.id = any(v.product_ids) and p.status = 'approved'), '[]'::jsonb))
$$;

-- Replaces the 3-argument version with one that also filters by material tag and type
drop function if exists public.list_videos(text, uuid, int);
create or replace function public.list_videos(
  p_category text default null, p_product uuid default null, p_limit int default 30, p_tag text default null, p_kind text default null)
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
      and (p_tag is null or lower(p_tag) = any(d.tags))
      and (p_kind is null or d.kind = p_kind)
    order by rank, d.sort desc, d.created_at desc
    limit least(greatest(coalesce(p_limit, 30), 1), 60)
  ) v
$$;

drop function if exists public.admin_save_video(uuid, text, text, text, uuid, uuid[], boolean, int);
create or replace function public.admin_save_video(
  p_id uuid, p_youtube_id text, p_title text, p_description text default '', p_category uuid default null,
  p_product_ids uuid[] default '{}', p_active boolean default true, p_sort int default 0,
  p_kind text default 'make', p_tags text[] default '{}')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v diy_videos;
  v_tags text[] := coalesce((select array_agg(distinct lower(trim(t))) from unnest(coalesce(p_tags, '{}')) t where trim(t) <> ''), '{}');
begin
  perform public._require_admin();
  if p_youtube_id is null or p_youtube_id !~ '^[A-Za-z0-9_-]{11}$' then raise exception 'That is not a valid YouTube video'; end if;
  if length(trim(coalesce(p_title, ''))) < 3 then raise exception 'Give the video a title'; end if;
  if coalesce(p_kind, 'make') not in ('make', 'reuse', 'care') then raise exception 'Invalid video type'; end if;
  if p_id is null then
    insert into diy_videos (youtube_id, title, description, category_id, product_ids, active, sort, kind, tags)
    values (p_youtube_id, trim(p_title), coalesce(trim(p_description), ''), p_category, coalesce(p_product_ids, '{}'),
            coalesce(p_active, true), coalesce(p_sort, 0), coalesce(p_kind, 'make'), v_tags)
    returning * into v;
  else
    update diy_videos set youtube_id = p_youtube_id, title = trim(p_title), description = coalesce(trim(p_description), ''),
      category_id = p_category, product_ids = coalesce(p_product_ids, '{}'), active = coalesce(p_active, true),
      sort = coalesce(p_sort, 0), kind = coalesce(p_kind, 'make'), tags = v_tags
    where id = p_id returning * into v;
    if v.id is null then raise exception 'Video not found'; end if;
  end if;
  return jsonb_build_object('video', public._video_json(v));
end $$;

revoke execute on function public._video_json(public.diy_videos) from public, anon, authenticated;
revoke execute on function public.list_videos(text, uuid, int, text, text),
  public.admin_save_video(uuid, text, text, text, uuid, uuid[], boolean, int, text, text[]) from public, anon;
grant execute on function public.list_videos(text, uuid, int, text, text) to anon, authenticated;
grant execute on function public.admin_save_video(uuid, text, text, text, uuid, uuid[], boolean, int, text, text[]) to authenticated;
