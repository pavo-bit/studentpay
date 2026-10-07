-- 005_wallets.sql — closed-loop prototype wallet (NOT a bank account).
create table if not exists public.wallets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  currency char(3) not null default 'INR',
  balance numeric(12,2) not null default 0,
  status wallet_status not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
drop trigger if exists trg_wallets_updated on public.wallets;
create trigger trg_wallets_updated before update on public.wallets
  for each row execute function public.handle_updated_at();
