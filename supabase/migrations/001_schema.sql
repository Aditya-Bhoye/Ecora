-- Ecora database schema for Supabase (Postgres).
-- Run once in Supabase Dashboard -> SQL Editor -> New query -> paste -> Run.
-- Safe to re-run: every statement is idempotent.
--
-- The app never talks to these tables directly. The Flutter app only uses Supabase for
-- Google sign-in; all data goes through the Ecora API (server/), which connects as the
-- postgres role. RLS is enabled with no policies so the public anon/publishable key
-- (which ships inside the app) cannot read or write anything via the REST API.

-- ---------- helpers ----------

create or replace function public.set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- ---------- profiles (one row per Supabase auth user) ----------

create table if not exists public.profiles (
  id              uuid primary key references auth.users (id) on delete cascade,
  email           text not null unique,
  name            text not null default '',
  avatar_url      text,
  role            text not null default 'buyer' check (role in ('buyer', 'seller', 'admin')),
  phone           text,
  store_name      text,
  seller_verified boolean not null default false,
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create table if not exists public.addresses (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles (id) on delete cascade,
  full_name  text not null,
  phone      text not null,
  line1      text not null,
  line2      text,
  city       text not null,
  state      text not null,
  pincode    text not null check (pincode ~ '^\d{6}$'),
  is_default boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists addresses_user_idx on public.addresses (user_id);

-- ---------- catalogue ----------

create table if not exists public.categories (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique,
  slug       text not null unique,
  icon       text not null default 'leaf',
  created_at timestamptz not null default now()
);

create table if not exists public.products (
  id                  uuid primary key default gen_random_uuid(),
  seller_id           uuid not null references public.profiles (id) on delete cascade,
  category_id         uuid not null references public.categories (id) on delete restrict,
  title               text not null check (length(trim(title)) > 0),
  description         text not null,
  price               numeric(10, 2) not null check (price >= 0),
  mrp                 numeric(10, 2) not null check (mrp >= 0),
  stock               integer not null default 0 check (stock >= 0),
  images              text[] not null default '{}',
  materials           text not null default '',
  certifications      text[] not null default '{}' check (
    certifications <@ array['FSC', 'GOTS', 'Fair Trade', 'USDA Organic', 'Energy Star', 'Cradle to Cradle', 'B Corp', 'Vegan']
  ),
  recyclable          boolean not null default false,
  biodegradable       boolean not null default false,
  plastic_free        boolean not null default false,
  locally_made        boolean not null default false,
  carbon_footprint_kg numeric(8, 2) check (carbon_footprint_kg >= 0),
  eco_score           integer not null default 0 check (eco_score between 0 and 100),
  status              text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  rejection_reason    text,
  rating_avg          numeric(2, 1) not null default 0,
  rating_count        integer not null default 0,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create index if not exists products_status_created_idx on public.products (status, created_at desc);
create index if not exists products_category_idx on public.products (category_id);
create index if not exists products_seller_idx on public.products (seller_id);

-- ---------- cart ----------

create table if not exists public.cart_items (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete cascade,
  qty        integer not null check (qty >= 1),
  created_at timestamptz not null default now(),
  primary key (user_id, product_id)
);

-- ---------- orders ----------

create table if not exists public.orders (
  id                  uuid primary key default gen_random_uuid(),
  buyer_id            uuid not null references public.profiles (id),
  shipping_address    jsonb not null,
  subtotal            numeric(10, 2) not null,
  shipping            numeric(10, 2) not null,
  total               numeric(10, 2) not null,
  payment_method      text not null check (payment_method in ('razorpay', 'cod')),
  payment_status      text not null default 'pending' check (payment_status in ('pending', 'paid', 'failed', 'refunded')),
  razorpay_order_id   text,
  razorpay_payment_id text,
  razorpay_refund_id  text,
  paid_at             timestamptz,
  order_status        text not null default 'placed' check (order_status in ('placed', 'confirmed', 'shipped', 'delivered', 'cancelled')),
  status_history      jsonb not null default '[]',
  stock_reserved      boolean not null default false,
  from_cart           boolean not null default true,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create index if not exists orders_buyer_idx on public.orders (buyer_id, created_at desc);
create index if not exists orders_status_idx on public.orders (order_status);

create table if not exists public.order_items (
  id         bigint generated always as identity primary key,
  order_id   uuid not null references public.orders (id) on delete cascade,
  product_id uuid references public.products (id) on delete set null,
  seller_id  uuid not null references public.profiles (id),
  title      text not null,
  image      text,
  price      numeric(10, 2) not null,
  qty        integer not null check (qty >= 1)
);
create index if not exists order_items_order_idx on public.order_items (order_id);
create index if not exists order_items_seller_idx on public.order_items (seller_id);
create index if not exists order_items_product_idx on public.order_items (product_id);

-- ---------- reviews ----------

create table if not exists public.reviews (
  id         uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  rating     integer not null check (rating between 1 and 5),
  comment    text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (product_id, user_id)
);

-- ---------- updated_at triggers ----------

drop trigger if exists profiles_updated_at on public.profiles;
create trigger profiles_updated_at before update on public.profiles for each row execute function public.set_updated_at();
drop trigger if exists products_updated_at on public.products;
create trigger products_updated_at before update on public.products for each row execute function public.set_updated_at();
drop trigger if exists orders_updated_at on public.orders;
create trigger orders_updated_at before update on public.orders for each row execute function public.set_updated_at();
drop trigger if exists reviews_updated_at on public.reviews;
create trigger reviews_updated_at before update on public.reviews for each row execute function public.set_updated_at();

-- ---------- lock down the auto-generated REST API ----------

alter table public.profiles    enable row level security;
alter table public.addresses   enable row level security;
alter table public.categories  enable row level security;
alter table public.products    enable row level security;
alter table public.cart_items  enable row level security;
alter table public.orders      enable row level security;
alter table public.order_items enable row level security;
alter table public.reviews     enable row level security;

-- ---------- storage bucket for product photos (public read, uploads only via the API) ----------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images', 'product-images', true, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif'])
on conflict (id) do nothing;

-- ---------- store categories (edit freely; admins can also manage them via the API) ----------

insert into public.categories (name, slug, icon) values
  ('Bamboo Essentials',     'bamboo',        'bamboo'),
  ('Kitchen & Dining',      'kitchen',       'kitchen'),
  ('Personal Care',         'personal-care', 'water'),
  ('Home Cleaning',         'cleaning',      'cleaning'),
  ('Fashion & Accessories', 'fashion',       'shirt'),
  ('Bags & Totes',          'bags',          'bag-handle'),
  ('Stationery & Office',   'stationery',    'pencil'),
  ('Garden & Plants',       'garden',        'flower')
on conflict (slug) do update set name = excluded.name, icon = excluded.icon;
