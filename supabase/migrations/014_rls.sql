-- 014_rls.sql — RLS enabled on every user-owned table. No USING (true).
alter table public.profiles enable row level security;
alter table public.financial_profiles enable row level security;
alter table public.wallets enable row level security;
alter table public.transactions enable row level security;
alter table public.transaction_categories enable row level security;
alter table public.recurring_expenses enable row level security;
alter table public.budgets enable row level security;
alter table public.savings_goals enable row level security;
alter table public.goal_contributions enable row level security;
alter table public.expense_groups enable row level security;
alter table public.group_members enable row level security;
alter table public.group_expenses enable row level security;
alter table public.expense_splits enable row level security;
alter table public.debts enable row level security;
alter table public.settlements enable row level security;
alter table public.financial_insights enable row level security;
alter table public.notifications enable row level security;

-- Helper: is caller a member of the group?
create or replace function public.is_group_member(g uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.group_members m
    where m.group_id = g and m.user_id = auth.uid()
  );
$$;

-- Helper: group of an expense / split.
create or replace function public.group_of_expense(e uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select group_id from public.group_expenses where id = e;
$$;

-- ---- profiles / financial_profiles / wallets (owner-only) ----
drop policy if exists p_profiles_self on public.profiles;
create policy p_profiles_self on public.profiles
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists p_fin_self on public.financial_profiles;
create policy p_fin_self on public.financial_profiles
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
-- Wallets: read own; balance mutations only via RPC (no direct update of balance).
drop policy if exists p_wallets_select on public.wallets;
create policy p_wallets_select on public.wallets
  for select using (auth.uid() = user_id);
drop policy if exists p_wallets_insert on public.wallets;
create policy p_wallets_insert on public.wallets
  for insert with check (auth.uid() = user_id);
drop policy if exists p_wallets_update on public.wallets;
create policy p_wallets_update on public.wallets
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- ---- transactions: select/insert own; NO direct update/delete of amounts ----
drop policy if exists p_txn_select on public.transactions;
create policy p_txn_select on public.transactions
  for select using (auth.uid() = user_id);
drop policy if exists p_txn_insert on public.transactions;
create policy p_txn_insert on public.transactions
  for insert with check (auth.uid() = user_id);

-- Categories are readable reference data by any signed-in user.
drop policy if exists p_cat_read on public.transaction_categories;
create policy p_cat_read on public.transaction_categories
  for select using (auth.role() = 'authenticated');

-- ---- recurring / budgets / goals / contributions ----
drop policy if exists p_rec_self on public.recurring_expenses;
create policy p_rec_self on public.recurring_expenses
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists p_bud_self on public.budgets;
create policy p_bud_self on public.budgets
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists p_goals_self on public.savings_goals;
create policy p_goals_self on public.savings_goals
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);
-- Contributions: insert only via RPC-validated path for own goals; read own.
drop policy if exists p_contrib_select on public.goal_contributions;
create policy p_contrib_select on public.goal_contributions
  for select using (auth.uid() = user_id);

-- ---- groups: owner manages group; members read; membership via RPC ----
drop policy if exists p_groups_member_read on public.expense_groups;
create policy p_groups_member_read on public.expense_groups
  for select using (auth.uid() = owner_id or public.is_group_member(id));
drop policy if exists p_groups_owner_write on public.expense_groups;
create policy p_groups_owner_write on public.expense_groups
  for insert with check (auth.uid() = owner_id);
drop policy if exists p_groups_owner_update on public.expense_groups;
create policy p_groups_owner_update on public.expense_groups
  for update using (auth.uid() = owner_id) with check (auth.uid() = owner_id);
drop policy if exists p_members_read on public.group_members;
create policy p_members_read on public.group_members
  for select using (public.is_group_member(group_id));
drop policy if exists p_gexpense_member_read on public.group_expenses;
create policy p_gexpense_member_read on public.group_expenses
  for select using (public.is_group_member(group_id));
drop policy if exists p_splits_member_read on public.expense_splits;
create policy p_splits_member_read on public.expense_splits
  for select using (public.is_group_member(public.group_of_expense(expense_id)));

-- ---- debts/settlements: only involved parties ----
drop policy if exists p_debts_party on public.debts;
create policy p_debts_party on public.debts
  for select using (auth.uid() = creditor_id or auth.uid() = debtor_id);
drop policy if exists p_settle_party on public.settlements;
create policy p_settle_party on public.settlements
  for select using (auth.uid() = payer_id or auth.uid() = receiver_id);

-- ---- insights / notifications: owner read; writes server-side ----
drop policy if exists p_insights_self on public.financial_insights;
create policy p_insights_self on public.financial_insights
  for select using (auth.uid() = user_id);
drop policy if exists p_insights_read_update on public.financial_insights;
create policy p_insights_read_update on public.financial_insights
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists p_notif_self on public.notifications;
create policy p_notif_self on public.notifications
  for select using (auth.uid() = user_id);
drop policy if exists p_notif_read_update on public.notifications;
create policy p_notif_read_update on public.notifications
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
