-- 006_transactions.sql — immutable-once-completed ledger entries.
create table if not exists public.transaction_categories (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  wallet_id uuid not null references public.wallets(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete cascade,
  transaction_type txn_type not null default 'payment',
  direction txn_direction not null,
  amount numeric(12,2) not null check (amount > 0),
  category_id uuid references public.transaction_categories(id),
  merchant_name text,
  description text,
  payment_method payment_method not null default 'student_pay',
  reference_id text not null,
  idempotency_key text,
  status txn_status not null default 'completed',
  balance_after numeric(12,2),
  safe_spend_after numeric(12,2),
  is_planned boolean not null default false,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint uq_transactions_reference unique (user_id, reference_id)
);

-- Completed rows are append-only: block UPDATE/DELETE once completed.
create or replace function public.forbid_completed_txn_mutation()
returns trigger language plpgsql as $$
begin
  if old.status = 'completed' then
    raise exception 'Completed transactions are immutable (use a corrective transaction).';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_txn_immutable on public.transactions;
create trigger trg_txn_immutable before update or delete on public.transactions
  for each row execute function public.forbid_completed_txn_mutation();
