create schema taiwanbase_internal;
revoke all on schema taiwanbase_internal from public, anon, authenticated;

create function taiwanbase_internal.read_public_site_settings()
returns table (key text, value jsonb, description text, updated_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  select s.key,s.value,s.description,s.updated_at
  from public.site_settings s
  where s.is_public is true;
$$;

revoke all on function taiwanbase_internal.read_public_site_settings() from public, anon, authenticated;
grant execute on function taiwanbase_internal.read_public_site_settings() to anon, authenticated;

create or replace view public.site_settings_public
with (security_invoker = true, security_barrier = true)
as select key, value, description, updated_at
from taiwanbase_internal.read_public_site_settings();
