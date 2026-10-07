-- 013_indexes.sql
create index if not exists idx_txn_user_created on public.transactions (user_id, created_at desc);
create index if not exists idx_txn_wallet_created on public.transactions (wallet_id, created_at desc);
create index if not exists idx_txn_category on public.transactions (category_id);
create index if not exists idx_txn_reference on public.transactions (user_id, reference_id);
create index if not exists idx_goals_user on public.savings_goals (user_id);
create index if not exists idx_contrib_goal_created on public.goal_contributions (goal_id, created_at desc);
create index if not exists idx_groups_owner on public.expense_groups (owner_id);
create index if not exists idx_members_group_user on public.group_members (group_id, user_id);
create index if not exists idx_debts_creditor on public.debts (creditor_id);
create index if not exists idx_debts_debtor on public.debts (debtor_id);
create index if not exists idx_notifications_user_created on public.notifications (user_id, created_at desc);
create index if not exists idx_insights_user_created on public.financial_insights (user_id, created_at desc);
