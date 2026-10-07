-- 004_financial_profiles.sql — raw inputs only; derived metrics
-- (flexible income, safe-daily-spend, wellness) are computed, not stored.
create table if not exists public.financial_profiles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  monthly_income numeric(12,2) not null default 0 check (monthly_income >= 0),
  income_frequency text not null default 'monthly',
  other_regular_income numeric(12,2) not null default 0 check (other_regular_income >= 0),
  hostel_expense numeric(12,2) not null default 0 check (hostel_expense >= 0),
  mess_expense numeric(12,2) not null default 0 check (mess_expense >= 0),
  recharge_expense numeric(12,2) not null default 0 check (recharge_expense >= 0),
  transport_expense numeric(12,2) not null default 0 check (transport_expense >= 0),
  subscription_expense numeric(12,2) not null default 0 check (subscription_expense >= 0),
  other_recurring_expense numeric(12,2) not null default 0 check (other_recurring_expense >= 0),
  current_available_balance numeric(12,2) not null default 0,
  monthly_savings_target numeric(12,2) not null default 0 check (monthly_savings_target >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
drop trigger if exists trg_finprofiles_updated on public.financial_profiles;
create trigger trg_finprofiles_updated before update on public.financial_profiles
  for each row execute function public.handle_updated_at();
