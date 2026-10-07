-- 009_goals.sql — goals + per-user contributions; current_amount only
-- advances through add_goal_contribution RPC.
create table if not exists public.savings_goals (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  target_amount numeric(12,2) not null check (target_amount > 0),
  current_amount numeric(12,2) not null default 0 check (current_amount >= 0),
  target_date date,
  category text,
  icon text not null default 'savings',
  status goal_status not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
drop trigger if exists trg_goals_updated on public.savings_goals;
create trigger trg_goals_updated before update on public.savings_goals
  for each row execute function public.handle_updated_at();

create table if not exists public.goal_contributions (
  id uuid primary key default gen_random_uuid(),
  goal_id uuid not null references public.savings_goals(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  source text,
  note text,
  created_at timestamptz not null default now()
);
