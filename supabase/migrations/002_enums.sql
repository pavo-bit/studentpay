-- 002_enums.sql — constrained vocabularies for financial state.
do $$ begin create type txn_type as enum
  ('payment','transfer','receive','refund','top_up','adjustment'); exception when duplicate_object then null; end $$;
do $$ begin create type txn_direction as enum ('credit','debit'); exception when duplicate_object then null; end $$;
do $$ begin create type txn_status as enum
  ('pending','completed','failed','cancelled'); exception when duplicate_object then null; end $$;
do $$ begin create type payment_method as enum
  ('student_pay','upi','card','cash','bank_transfer','other'); exception when duplicate_object then null; end $$;
do $$ begin create type wallet_status as enum ('active','frozen','closed'); exception when duplicate_object then null; end $$;
do $$ begin create type goal_status as enum ('active','paused','completed','cancelled'); exception when duplicate_object then null; end $$;
do $$ begin create type split_status as enum ('pending','paid','cancelled'); exception when duplicate_object then null; end $$;
do $$ begin create type debt_status as enum ('open','settling','settled','cancelled'); exception when duplicate_object then null; end $$;
do $$ begin create type settlement_status as enum ('pending','completed','failed','cancelled'); exception when duplicate_object then null; end $$;
do $$ begin create type group_role as enum ('owner','admin','member'); exception when duplicate_object then null; end $$;
do $$ begin create type insight_severity as enum ('info','warning','critical'); exception when duplicate_object then null; end $$;
do $$ begin create type notification_severity as enum ('info','warning','critical'); exception when duplicate_object then null; end $$;
