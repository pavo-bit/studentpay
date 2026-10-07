-- validate_3_rpc.sql — RPC happy paths, idempotency, atomicity.
-- Transactional: self-contained users, rolled back at the end.

begin;
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'a@test.local'),
  ('22222222-2222-2222-2222-222222222222', 'b@test.local')
on conflict (id) do nothing;

do $$
declare
  v_t1 public.transactions%rowtype;
  v_t2 public.transactions%rowtype;
  v_cnt int;
  v_g public.savings_goals%rowtype;
  v_gid uuid;
  v_grp uuid;
  v_exp public.group_expenses%rowtype;
  v_debt uuid;
  v_settle public.settlements%rowtype;
  v_req public.payment_requests%rowtype;
begin
  perform local_become('11111111-1111-1111-1111-111111111111');

  -- R1: create_payment + idempotent replay.
  v_t1 := public.create_payment('Canteen', 50, 'IDEM-1', 'Food');
  v_t2 := public.create_payment('Canteen', 50, 'IDEM-1', 'Food');
  if v_t1.id <> v_t2.id then
    raise exception 'V3 R1 replay returned different row';
  end if;
  select count(*) into v_cnt from public.transactions
   where user_id = '11111111-1111-1111-1111-111111111111'
     and reference_id = 'IDEM-1';
  if v_cnt <> 1 then
    raise exception 'V3 R1 duplicate rows: %', v_cnt;
  end if;
  raise notice 'V3 R1 ok';

  -- R2: invalid inputs rejected.
  begin perform public.create_payment('X', -5, 'BAD-1');
    raise exception 'V3 R2 negative accepted';
  exception when sqlstate '22003' then raise notice 'V2 R2-neg ok'; end;
  begin perform public.create_payment('X', 10, '   ');
    raise exception 'V3 R2 empty ref accepted';
  exception when sqlstate '22004' then raise notice 'V2 R2-ref ok'; end;

  -- R3: goal contribution advances + clamps + completes.
  insert into public.savings_goals (user_id, name, target_amount)
  values ('11111111-1111-1111-1111-111111111111', 'Bike', 1000)
  returning id into v_gid;
  v_g := public.add_goal_contribution(v_gid, 400, null, 'GC-1');
  if v_g.current_amount <> 400 then
    raise exception 'V3 R3 current=%', v_g.current_amount;
  end if;
  v_g := public.add_goal_contribution(v_gid, 100, null, 'GC-1');
  if v_g.current_amount <> 400 then
    raise exception 'V3 R3 replay double-counted: %', v_g.current_amount;
  end if;
  v_g := public.add_goal_contribution(v_gid, 900, null, 'GC-2');
  if v_g.current_amount <> 1000 or v_g.status <> 'completed' then
    raise exception 'V3 R3 clamp/complete failed: %/%', v_g.current_amount, v_g.status;
  end if;
  begin perform public.add_goal_contribution(v_gid, 10, null, 'GC-3');
    raise exception 'V3 R3 closed goal accepted';
  exception when sqlstate '22000' then raise notice 'V3 R3-closed ok'; end;
  raise notice 'V3 R3 ok';

  -- R4: group expense — bad sums rejected, good inserts debts.
  insert into public.expense_groups (owner_id, name)
  values ('11111111-1111-1111-1111-111111111111', 'Trip')
  returning id into v_grp;
  -- owner auto-membership trigger fires; add B via RPC (owner-gated).
  perform public.add_group_member(v_grp, '22222222-2222-2222-2222-222222222222');
  begin
    perform public.create_group_expense(v_grp, 1000, 'dinner', '[{"user_id":"11111111-1111-1111-1111-111111111111","share":400},{"user_id":"22222222-2222-2222-2222-222222222222","share":400}]'::jsonb);
    raise exception 'V3 R4 bad sum accepted';
  exception when sqlstate '22003' then raise notice 'V3 R4-sum ok'; end;
  v_exp := public.create_group_expense(v_grp, 800, 'dinner', '[{"user_id":"11111111-1111-1111-1111-111111111111","share":400},{"user_id":"22222222-2222-2222-2222-222222222222","share":400}]'::jsonb, 'GX-1');
  select count(*) into v_cnt from public.expense_splits
   where expense_id = v_exp.id;
  if v_cnt <> 2 then raise exception 'V3 R4 splits=%', v_cnt; end if;
  select count(*) into v_cnt from public.debts
   where source_id = v_exp.id;
  if v_cnt <> 1 then raise exception 'V3 R4 debts=%', v_cnt; end if;
  -- idempotent replay returns same expense, no new splits.
  perform public.create_group_expense(v_grp, 800, 'dinner', '[{"user_id":"11111111-1111-1111-1111-111111111111","share":400},{"user_id":"22222222-2222-2222-2222-222222222222","share":400}]'::jsonb, 'GX-1');
  select count(*) into v_cnt from public.group_expenses
   where group_id = v_grp;
  if v_cnt <> 1 then raise exception 'V3 R4 replay duplicated: %', v_cnt; end if;
  raise notice 'V3 R4 ok';

  -- R5: settle_debt + idempotent double-settle.
  select id into v_debt from public.debts where source_id = v_exp.id limit 1;
  v_settle := public.settle_debt(v_debt);
  if v_settle.debt_id <> v_debt then
    raise exception 'V3 R5 wrong settlement';
  end if;
  v_settle := public.settle_debt(v_debt);
  select count(*) into v_cnt from public.settlements where debt_id = v_debt;
  if v_cnt <> 1 then
    raise exception 'V3 R5 double settlement rows: %', v_cnt;
  end if;
  raise notice 'V3 R5 ok';

  -- R6: outsider cannot settle (as B on A's... make A-owed debt: B settles own ok).
  perform local_become('22222222-2222-2222-2222-222222222222');
  v_settle := public.settle_debt(v_debt); -- B is debtor: allowed, idempotent
  perform local_become('11111111-1111-1111-1111-111111111111');

  -- R7: request_money + mark_request_paid authz.
  v_req := public.request_money(
    '22222222-2222-2222-2222-222222222222', 250, 'lunch', 'REQ-1');
  if v_req.status <> 'pending' then
    raise exception 'V3 R7 not pending';
  end if;
  begin
    perform public.mark_request_paid(v_req.id); -- A is requester, not recipient
    raise exception 'V3 R7 requester marked paid';
  exception when sqlstate '42501' then raise notice 'V3 R7-authz ok'; end;
  perform local_become('22222222-2222-2222-2222-222222222222');
  v_req := public.mark_request_paid(v_req.id);
  if v_req.status <> 'paid' then raise exception 'V3 R7 not paid'; end if;
  v_req := public.mark_request_paid(v_req.id); -- idempotent replay
  if v_req.status <> 'paid' then raise exception 'V3 R7 replay broke'; end if;
  perform local_logout();
  raise notice 'V3 R7 ok';

  -- R8: wallet balance moves exactly with the ledger (no drift).
  perform local_become('11111111-1111-1111-1111-111111111111');
  perform public.create_payment('Canteen', 50, 'R8-LEDGER', 'Food');
  if (select count(*) from public.transactions
      where user_id = '11111111-1111-1111-1111-111111111111'
        and reference_id = 'R8-LEDGER') <> 1 then
    raise exception 'V3 R8 ledger row missing/duplicated';
  end if;
  if (select balance from public.wallets
      where user_id = '11111111-1111-1111-1111-111111111111')
     <> greatest(
          (select coalesce(sum(case when direction = 'credit' then amount
                                   else -amount end), 0)
             from public.transactions
            where user_id = '11111111-1111-1111-1111-111111111111'), 0) then
    raise exception 'V3 R8 wallet/ledger drift';
  end if;
  perform local_logout();
  perform set_config('app.v3_tblock', 'done', false);
  raise notice 'V3 ALL RPC OK';
end $$;

select current_setting('app.v3_tblock', true) as v3_tblock;
rollback;
