-- ============================================================================
-- ADMIN (ONE-TIME): merge QueenChrollo into Ironman, then rename Ironman to
-- QueenChrollo.
-- ============================================================================
-- Run by hand in the Supabase SQL editor. NOT a migration.
-- Based on supabase/admin/merge_accounts.sql, with these differences:
--   • names match EXACTLY (case-sensitive): 'Ironman' and 'QueenChrollo';
--   • Ironman's guild is kept if both accounts are in a guild;
--   • per-item / per-stock balances are ADDED, not dropped, where both
--     accounts have a row: escrow, trade_claims, lucky_tokens, clam_positions.
--
-- KEPT account   = Ironman       (keeps its device + recovery code)
-- MERGED account = QueenChrollo  (gives up its name + server assets)
--
-- Result: Ironman is renamed 'QueenChrollo' and holds both accounts' server
-- data. The old QueenChrollo row is kept, emptied, unlinked from its device and
-- renamed 'QueenChrollo_old'.
--
-- Only SERVER data moves (tokens, Benjamins, horses, listings, escrow, guild,
-- trades, Clam Market, Play Tokens, badges, ...). Coins, items and levels live
-- in each device's local save and are NOT touched.
--
-- BEFORE RUNNING: take a database backup (Dashboard -> Database -> Backups).
-- Everything in STEP 2 runs in one transaction; any error rolls it all back.
-- ============================================================================


-- ── STEP 1: PREVIEW (read-only). Check both accounts before merging. ────────
select username, id, token_balance, benjamin_balance, created_at,
       left(device_hash, 12) as device
from public.accounts
where username in ('Ironman', 'QueenChrollo');

-- Active guild membership of each (Ironman's is kept if both have one).
select a.username, g.name as guild, m.role
from public.guild_members m
join public.accounts a on a.id = m.account_id
join public.guilds g   on g.id = m.guild_id
where a.username in ('Ironman', 'QueenChrollo') and m.left_at is null;

-- Balances that will be ADDED together.
select 'escrow' as tbl, a.username, e.item_key as what, e.quantity::numeric as amount
from public.escrow e join public.accounts a on a.id = e.account_id
where a.username in ('Ironman', 'QueenChrollo')
union all
select 'trade_claims', a.username, t.item_key, t.quantity
from public.trade_claims t join public.accounts a on a.id = t.account_id
where a.username in ('Ironman', 'QueenChrollo')
union all
select 'lucky_tokens', a.username, 'balance', l.balance
from public.lucky_tokens l join public.accounts a on a.id = l.account_id
where a.username in ('Ironman', 'QueenChrollo')
union all
select 'clam_positions', a.username, c.stock || ' (month ' || c.month_start::date || ')', c.principal
from public.clam_positions c join public.accounts a on a.id = c.account_id
where a.username in ('Ironman', 'QueenChrollo')
order by 1, 3, 2;

-- Open trades BETWEEN the two accounts (must be cancelled in-game first).
select t.id, t.status, t.created_at
from public.trades t
join public.accounts i on i.id = t.initiator_id
join public.accounts p on p.id = t.partner_id
where t.status = 'open'
  and ((i.username = 'Ironman' and p.username = 'QueenChrollo')
    or (i.username = 'QueenChrollo' and p.username = 'Ironman'));


-- ── STEP 2: MERGE. ───────────────────────────────────────────────────────────
do $$
declare
    v_keep_name  text := 'Ironman';       -- kept account (device + recovery code)
    v_merge_name text := 'QueenChrollo';  -- merged in; its name goes to Ironman
    v_old     public.accounts%rowtype;    -- QueenChrollo
    v_cur     public.accounts%rowtype;    -- Ironman
    v_cur_guild uuid;
    v_old_guild uuid;
    r         record;
    v_n       bigint;
    v_report  text := '';
begin
    -- Exact, case-sensitive match.
    select * into v_old from public.accounts where username = v_merge_name for update;
    select * into v_cur from public.accounts where username = v_keep_name  for update;
    if v_old.id is null then raise exception 'Account % not found (exact name)', v_merge_name; end if;
    if v_cur.id is null then raise exception 'Account % not found (exact name)', v_keep_name; end if;
    if v_old.id = v_cur.id then raise exception 'Same account'; end if;

    -- Safety: an open trade between the two would become Ironman trading with
    -- itself. Stop and have it cancelled in-game (which returns its items).
    if exists (select 1 from public.trades
               where status = 'open'
                 and ((initiator_id = v_old.id and partner_id = v_cur.id)
                   or (initiator_id = v_cur.id and partner_id = v_old.id))) then
        raise exception 'Open trade between % and % — cancel it in-game first', v_keep_name, v_merge_name;
    end if;

    -- ── Guild: Ironman's guild wins. ──
    select guild_id into v_cur_guild from public.guild_members
     where account_id = v_cur.id and left_at is null limit 1;
    select guild_id into v_old_guild from public.guild_members
     where account_id = v_old.id and left_at is null limit 1;
    if v_cur_guild is not null and v_old_guild is not null and v_cur_guild <> v_old_guild then
        -- Ending QueenChrollo's membership would leave her guild leaderless.
        if exists (select 1 from public.guilds where id = v_old_guild and leader_id = v_old.id) then
            raise exception '% leads a different guild — transfer that leadership in-game first', v_merge_name;
        end if;
        update public.guild_members set left_at = now()
         where account_id = v_old.id and left_at is null;
        v_report := v_report || E'\n  both were in a guild: kept Ironman''s guild, ended QueenChrollo''s membership';
    end if;

    -- ── Add balances where both accounts have the same row. ──
    -- escrow (account_id, item_key)
    update public.escrow c set quantity = c.quantity + o.quantity
      from public.escrow o
     where c.account_id = v_cur.id and o.account_id = v_old.id and o.item_key = c.item_key;
    get diagnostics v_n = row_count;
    delete from public.escrow o
     where o.account_id = v_old.id
       and exists (select 1 from public.escrow c where c.account_id = v_cur.id and c.item_key = o.item_key);
    if v_n > 0 then v_report := v_report || format(E'\n  escrow: %s item(s) added together', v_n); end if;

    -- trade_claims (account_id, item_key)
    update public.trade_claims c set quantity = c.quantity + o.quantity
      from public.trade_claims o
     where c.account_id = v_cur.id and o.account_id = v_old.id and o.item_key = c.item_key;
    get diagnostics v_n = row_count;
    delete from public.trade_claims o
     where o.account_id = v_old.id
       and exists (select 1 from public.trade_claims c where c.account_id = v_cur.id and c.item_key = o.item_key);
    if v_n > 0 then v_report := v_report || format(E'\n  trade_claims: %s item(s) added together', v_n); end if;

    -- lucky_tokens (one row per account): add balances; carry stays a fraction.
    update public.lucky_tokens c set
        balance = c.balance + o.balance + floor(c.carry + o.carry)::bigint,
        carry   = (c.carry + o.carry) - floor(c.carry + o.carry)
      from public.lucky_tokens o
     where c.account_id = v_cur.id and o.account_id = v_old.id;
    get diagnostics v_n = row_count;
    if v_n > 0 then
        delete from public.lucky_tokens where account_id = v_old.id;
        v_report := v_report || E'\n  lucky_tokens: Play Token balances added together';
    end if;

    -- clam_positions (account_id, stock): add only when both are in the same
    -- month; otherwise stop (have the player open the Clam Market to settle).
    if exists (select 1 from public.clam_positions c
                 join public.clam_positions o on o.stock = c.stock
                where c.account_id = v_cur.id and o.account_id = v_old.id
                  and c.month_start <> o.month_start) then
        raise exception 'Clam Market positions are in different months — open the Clam Market on both accounts to settle, then rerun';
    end if;
    update public.clam_positions c set
        principal     = c.principal + o.principal,
        entry_count   = c.entry_count + o.entry_count,
        token_seconds = c.token_seconds + o.token_seconds
      from public.clam_positions o
     where c.account_id = v_cur.id and o.account_id = v_old.id and o.stock = c.stock;
    get diagnostics v_n = row_count;
    delete from public.clam_positions o
     where o.account_id = v_old.id
       and exists (select 1 from public.clam_positions c where c.account_id = v_cur.id and c.stock = o.stock);
    if v_n > 0 then v_report := v_report || format(E'\n  clam_positions: %s stock(s) added together', v_n); end if;

    -- ── Move every remaining account reference from QueenChrollo to Ironman. ──
    for r in
        select distinct cl.relname as tbl, att.attname as col
        from pg_constraint con
        join pg_class cl      on cl.oid = con.conrelid
        join pg_namespace ns  on ns.oid = cl.relnamespace
        join pg_attribute att on att.attrelid = con.conrelid and att.attnum = any(con.conkey)
        where con.contype = 'f'
          and con.confrelid = 'public.accounts'::regclass
          and ns.nspname = 'public'
        union
        select c.table_name, c.column_name
        from information_schema.columns c
        where c.table_schema = 'public'
          and c.data_type = 'uuid'
          and c.table_name <> 'accounts'
          and c.column_name in ('account_id', 'owner_id', 'seller_id', 'buyer_id',
                                'leader_id', 'enqueued_by', 'trainer_id', 'for_sale_by',
                                'initiator_id', 'partner_id', 'closed_by')
    loop
        begin
            execute format('update public.%I set %I = $1 where %I = $2', r.tbl, r.col, r.col)
            using v_cur.id, v_old.id;
            get diagnostics v_n = row_count;
            if v_n > 0 then
                v_report := v_report || format(E'\n  %s.%s: %s row(s) moved', r.tbl, r.col, v_n);
            end if;
        exception when unique_violation then
            -- A row clashes with one Ironman already has (e.g. the same mission
            -- slot, profile or badge). Move rows one at a time; only clashing
            -- ones are dropped and Ironman's copy stays.
            declare
                v_ctid    tid;
                v_moved   int := 0;
                v_dropped int := 0;
            begin
                for v_ctid in execute format('select ctid from public.%I where %I = $1', r.tbl, r.col)
                    using v_old.id
                loop
                    begin
                        execute format('update public.%I set %I = $1 where ctid = $2', r.tbl, r.col)
                        using v_cur.id, v_ctid;
                        v_moved := v_moved + 1;
                    exception when unique_violation then
                        execute format('delete from public.%I where ctid = $1', r.tbl) using v_ctid;
                        v_dropped := v_dropped + 1;
                    end;
                end loop;
                v_report := v_report || format(E'\n  %s.%s: %s moved, %s duplicate(s) dropped',
                    r.tbl, r.col, v_moved, v_dropped);
            end;
        end;
    end loop;

    -- If Ironman now leads a guild (e.g. both were in QueenChrollo's guild and
    -- she led it), make Ironman's member row match.
    update public.guild_members m set role = 'leader'
      from public.guilds g
     where g.leader_id = v_cur.id and m.guild_id = g.id
       and m.account_id = v_cur.id and m.left_at is null and m.role <> 'leader';

    -- Free the name: empty and unlink the old row (kept for the record).
    update public.accounts set
        username         = left(username, 12) || '_old',
        token_balance    = 0,
        benjamin_balance = 0,
        device_hash      = 'merged-into:' || v_cur.id::text
    where id = v_old.id;

    -- Ironman: QueenChrollo's exact name + combined balances. Device and
    -- recovery code are NOT touched.
    update public.accounts set
        username         = v_old.username,
        token_balance    = token_balance + coalesce(v_old.token_balance, 0),
        benjamin_balance = coalesce(benjamin_balance, 0) + coalesce(v_old.benjamin_balance, 0),
        money_gun_owned  = coalesce(money_gun_owned, false) or coalesce(v_old.money_gun_owned, false)
    where id = v_cur.id;

    -- Higher levels win (columns from later migrations; skipped if absent).
    begin
        execute 'update public.accounts a set
                   money_gun_level = greatest(coalesce(a.money_gun_level,0), coalesce(o.money_gun_level,0))
                 from public.accounts o where a.id = $1 and o.id = $2'
        using v_cur.id, v_old.id;
    exception when undefined_column then null; end;
    begin
        execute 'update public.accounts a set
                   prestige_training_level = greatest(a.prestige_training_level, o.prestige_training_level),
                   prestige_stable_level   = greatest(a.prestige_stable_level,   o.prestige_stable_level)
                 from public.accounts o where a.id = $1 and o.id = $2'
        using v_cur.id, v_old.id;
    exception when undefined_column then null; end;

    raise notice E'Merged % into % (now named %): tokens +%, benjamins +% %',
        v_merge_name, v_keep_name, v_old.username,
        coalesce(v_old.token_balance, 0), coalesce(v_old.benjamin_balance, 0), v_report;
end $$;


-- ── STEP 3: CHECK. Expect 'QueenChrollo' (Ironman's device) and an emptied
-- 'QueenChrollo_old'. No row should be named Ironman any more. ───────────────
select username, token_balance, benjamin_balance, left(device_hash, 16) as device
from public.accounts
where username in ('QueenChrollo', 'QueenChrollo_old', 'Ironman');
