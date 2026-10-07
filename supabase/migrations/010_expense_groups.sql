-- 010_expense_groups.sql
create table if not exists public.expense_groups (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
drop trigger if exists trg_groups_updated on public.expense_groups;
create trigger trg_groups_updated before update on public.expense_groups
  for each row execute function public.handle_updated_at();

create table if not exists public.group_members (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.expense_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role group_role not null default 'member',
  joined_at timestamptz not null default now(),
  constraint uq_group_member unique (group_id, user_id)
);

create table if not exists public.group_expenses (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.expense_groups(id) on delete cascade,
  paid_by uuid not null references auth.users(id),
  total_amount numeric(12,2) not null check (total_amount > 0),
  description text,
  category_id uuid references public.transaction_categories(id),
  created_at timestamptz not null default now()
);

create table if not exists public.expense_splits (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.group_expenses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  share_amount numeric(12,2) not null check (share_amount >= 0),
  status split_status not null default 'pending',
  settled_at timestamptz,
  constraint uq_expense_user unique (expense_id, user_id)
);
