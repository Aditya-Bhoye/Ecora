-- Public app configuration the app reads at runtime (no secrets here).
-- online_payments is switched on by tools/deploy.js once the Cashfree secrets are set.
insert into public.app_settings (key, value) values ('online_payments', 'false') on conflict do nothing;

create or replace function public.app_config() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'onlinePayments', coalesce((select value from app_settings where key = 'online_payments'), 'false') = 'true',
    'freeShippingAbove', 499,
    'shippingFee', 40)
$$;
revoke execute on function public.app_config() from public;
grant execute on function public.app_config() to anon, authenticated;
