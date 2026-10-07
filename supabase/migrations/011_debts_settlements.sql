-- 011_debts_settlements.sql
create table if not exists public.debts (
  id uuid primary key default gen_random_uuid(),
  creditor_id uuid not null references auth.users(id) on delete cascade,
  debtor_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  source_type text,
  source_id uuid,
  status debt_status not null default 'open',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (creditor_id <> debtor_id)
);
drop trigger if exists trg_debts_updated on public.debts;
create trigger trg_debts_updated before update on public.debts
  for each row execute function public.handle_updated_at();

create table if not exists public.settlements (
  id uuid primary key default gen_random_uuid(),
  debt_id uuid not null references public.debts(id) on delete cascade,
  payer_id uuid not null references auth.users(id),
  receiver_id uuid not null references auth.users(id),
  amount numeric(12,2) not null check (amount > 0),
  status settlement_status not null default 'completed',
  reference_id text not null,
  created_at timestamptz not null default now(),
  check (payer_id <> receiver_id),
  constraint uq_settlement_reference unique (reference_id)
);
