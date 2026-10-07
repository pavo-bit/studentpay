-- 008_budgets_recurring.sql
create table if not exists public.recurring_expenses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  category_id uuid references public.transaction_categories(id),
  amount numeric(12,2) not null check (amount > 0),
  frequency text not null default 'monthly',
  next_due_date date,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
drop trigger if exists trg_recurring_updated on public.recurring_expenses;
create trigger trg_recurring_updated before update on public.recurring_expenses
  for each row execute function public.handle_updated_at();

create table if not exists public.budgets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  category_id uuid references public.transaction_categories(id),
  period text not null default 'monthly',
  limit_amount numeric(12,2) not null check (limit_amount > 0),
  start_date date not null,
  end_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date is null or end_date >= start_date)
);
drop trigger if exists trg_budgets_updated on public.budgets;
create trigger trg_budgets_updated before update on public.budgets
  for each row execute function public.handle_updated_at();
