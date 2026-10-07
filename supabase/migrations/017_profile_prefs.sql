-- 017_profile_prefs.sql — additive only: allowance day preference.
-- No existing columns touched; RLS policies from 014_rls.sql already
-- scope financial_profiles to auth.uid() = user_id.
alter table public.financial_profiles
  add column if not exists allowance_day smallint not null default 1
    check (allowance_day between 1 and 28);
