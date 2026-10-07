-- 001_extensions.sql — required Postgres extensions.
create extension if not exists "pgcrypto";
create extension if not exists "uuid-ossp";

-- Shared updated_at trigger.
create or replace function public.handle_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;
