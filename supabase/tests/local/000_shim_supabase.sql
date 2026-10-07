-- 000_shim_supabase.sql — LOCAL VALIDATION ONLY. Never committed as a
-- migration, never pushed to cloud.
--
-- Minimal stand-ins for the Supabase platform schemas so the repository
-- migration chain (001–020) can execute against stock PostgreSQL:
--   auth.users(id) + auth.uid() / auth.role() backed by GUCs that mimic
--   the JWT claims PostgREST sets (request.jwt.claims JSON + role).
--   storage.buckets / storage.objects + storage.foldername().
--
-- Fidelity notes (honest limits of this harness):
-- - RLS policies, triggers, RPC SECURITY DEFINER/INVOKER semantics and
--   constraint behavior are REAL Postgres — fully validated.
-- - What is NOT validated here: GoTrue JWT issuance, PostgREST <-> JWT
--   wiring, realtime, and the Deno edge runtime. Those need the full
--   Supabase stack / cloud project.

create schema if not exists auth;
create schema if not exists storage;

-- auth.users: only the columns migrations reference.
create table if not exists auth.users (
  id uuid primary key default gen_random_uuid(),
  email text,
  created_at timestamptz not null default now()
);

-- Mimics Supabase's auth.uid(): subject of request.jwt.claims.
create or replace function auth.uid() returns uuid
language sql stable
as $$
  select nullif(current_setting('request.jwt.claims', true)::json->>'sub', '')::uuid
$$;

create or replace function auth.role() returns text
language sql stable
as $$
  select coalesce(current_setting('request.jwt.claims', true)::json->>'role', 'anon')
$$;

-- storage shims (buckets/objects + foldername helper used by 016).
create table if not exists storage.buckets (
  id text primary key,
  name text not null,
  public boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets(id),
  name text not null,
  owner uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_storage_object unique (bucket_id, name)
);

create or replace function storage.foldername(name text)
returns text[]
language sql immutable
as $$
  select string_to_array(name, '/')
$$;

-- Test helper: become a user (sets the JWT-claims GUC + role).
create or replace function local_become(uid uuid, role text default 'authenticated')
returns void
language plpgsql
as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', role)::text, false);
  execute format('set role %I', role);
end;
$$;

-- Test helper: drop back to anon.
create or replace function local_logout()
returns void
language plpgsql
as $$
begin
  -- Valid anon claims (like PostgREST sends), not an empty string:
  -- auth.uid()/auth.role() must keep parsing.
  perform set_config('request.jwt.claims',
    '{"role":"anon"}', false);
  reset role;
end;
$$;

-- Authenticated + anon roles must exist for RLS GRANT paths.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin bypassrls;
  end if;
end $$;

-- Supabase default privileges (emulated): anon/authenticated can USE the
-- auth + storage schemas and call uid()/role(); RLS policies then filter.
-- Without these, auth.uid() itself raises under test roles.
grant usage on schema auth to anon, authenticated;
grant usage on schema storage to anon, authenticated;
grant select on auth.users to anon, authenticated;
grant select on storage.buckets to anon, authenticated;
grant select on storage.objects to anon, authenticated;
