#!/bin/bash
# Usage: bash supabase/tests/testdb.sh && node supabase/tests/rpc.test.js   (needs Docker; port 55432)
# Throwaway Postgres 17 that imitates Supabase (roles, auth.uid()/auth.jwt(), storage.buckets), with all migrations applied.
docker rm -f eco-pg-test >/dev/null 2>&1
docker run -d --name eco-pg-test -e POSTGRES_PASSWORD=test -p 55432:5432 postgres:17 >/dev/null
for i in $(seq 1 40); do docker exec eco-pg-test pg_isready -U postgres >/dev/null 2>&1 && break; sleep 1; done
sleep 1
docker exec -i eco-pg-test psql -U postgres -q -v ON_ERROR_STOP=1 <<'SQL'
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
grant usage on schema public to anon, authenticated, service_role;
create schema auth; grant usage on schema auth to anon, authenticated, service_role;
create table auth.users (id uuid primary key, email text, raw_user_meta_data jsonb default '{}', raw_app_meta_data jsonb default '{}');
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
create schema extensions; grant usage on schema extensions to anon, authenticated, service_role;
create schema storage; create table storage.buckets (id text primary key, name text, public bool, file_size_limit bigint, allowed_mime_types text[]);
SQL
cd /mnt/e/Eco/supabase/tools && DATABASE_URL=postgres://postgres:test@127.0.0.1:55432/postgres DATABASE_SSL=false node migrate.js
