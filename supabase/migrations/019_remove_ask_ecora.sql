-- Ask Ecora (the AI shopping assistant) has been removed from the app, so its daily quota goes too.
drop function if exists public.ai_take_quota(uuid, int);
drop table if exists public.ai_usage;
