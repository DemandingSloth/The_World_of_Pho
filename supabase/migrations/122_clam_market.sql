-- ============================================================================
-- Migration 122: The Clam Market (Black Pearl extra) + Benjamin retune
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace).
--
-- CLAM MARKET — invest marketplace tokens in five "stocks", each tracking how
-- much of something exists in the whole game:
--   tokens     all marketplace tokens: player balances + Bank token investments
--              + guild banks + tokens invested here (investing only diverts them)
--   benjamins  all Benjamins in player wallets
--   horses     all active horses (retiring to the pasture lowers it)
--   market     every item listed on the Online Market + held in escrow
--   stockpile  every item in every guild stockpile
--
-- Dividends: paid for each calendar month (UTC), credited on the player's next
-- Clam Market visit on/after the 1st. A month's dividend =
--     principal-time share of the month  x  base rate  x  index
-- base rate by Black Pearl level: L1-4 1%, L5-9 1.5%, L10-14 2%, L15 3%
-- (the highest level the client has reported, stored on accounts.clam_level).
-- Stocks unlock for buying at Black Pearl L1 (Tokens, Benjamins),
-- L5 (Horses, Market Inventory) and L10 (Guild Stockpile).
-- where index = stock count at month end / the position's buy-in count,
-- clamped to 0.5 .. 2.0. Time is pro-rated by the second: tokens invested for
-- 3 days of a 30-day month earn 3/30 of a full month's dividend. Withdraw any
-- time for exactly what you put in (no gain or loss on the principal).
-- No per-player cap.
--
-- Investing needs Black Pearl Level 1+ and the shop slotted (or maxed); the
-- client REPORTS level + active (same trust model as the Bank, migration 118).
-- Withdrawing and dividends work any time.
--
-- GLOBAL BONUS from total tokens invested by everyone (applies to all players
-- while the total stays above the threshold):
--   >= 1B   +10%   >= 5B   +20%   >= 25B  +35%   >= 100B  +50%
-- to (a) horse cup prize coins and (b) Money Gun Benjamin printing.
--
-- BENJAMIN RETUNE (was 2^level / hour and 10 min per Benjamin rushed):
--   print rate = round(2^(level/2)) / hour  (L0 1, L2 2, L4 4, L6 8, L8 16, L10 32)
--                x the Clam Market bonus
--   rush       = 5 minutes per Benjamin
--
-- RPCs:
--   clam_status(device_hash, level)                        -> full state (settles dividends)
--   clam_invest(device_hash, stock, amount, level, active) -> state
--   clam_withdraw(device_hash, stock, amount)              -> state
-- Errors: account_not_found, clam_locked, clam_inactive, bad_stock, bad_amount,
--         stock_locked, insufficient_tokens, not_enough_invested
-- ============================================================================

create table if not exists public.clam_positions (
    account_id    uuid        not null references public.accounts(id) on delete cascade,
    stock         text        not null check (stock in ('tokens','benjamins','horses','market','stockpile')),
    principal     bigint      not null default 0 check (principal >= 0),
    entry_count   numeric     not null default 0,   -- principal-weighted stock count at buy-in
    token_seconds numeric     not null default 0,   -- principal x seconds in the current month
    accrued_at    timestamptz not null default now(),
    month_start   timestamptz not null default (date_trunc('month', now() at time zone 'utc') at time zone 'utc'),
    primary key (account_id, stock)
);
alter table public.clam_positions enable row level security;  -- no client policies

-- Stock counts snapshotted once per month boundary (first settle after it).
create table if not exists public.clam_month_counts (
    month_end  timestamptz not null,
    stock      text        not null,
    cnt        numeric     not null,
    primary key (month_end, stock)
);
alter table public.clam_month_counts enable row level security;

-- Dividend history (for the client's "paid" list and auditing).
create table if not exists public.clam_dividends (
    id         uuid        primary key default gen_random_uuid(),
    account_id uuid        not null references public.accounts(id) on delete cascade,
    stock      text        not null,
    month_end  timestamptz not null,
    amount     bigint      not null,
    idx        numeric     not null,
    created_at timestamptz not null default now()
);
alter table public.clam_dividends enable row level security;
create index if not exists clam_dividends_acct on public.clam_dividends (account_id, created_at desc);


-- Highest Black Pearl level the client has reported (shop levels never drop).
-- Drives the base dividend rate and which stocks can be bought.
alter table public.accounts
    add column if not exists clam_level int not null default 0;


-- ── Tuning ──────────────────────────────────────────────────────────────────
-- Base dividend per month by Black Pearl level:
--   L1-4 1.0%   L5-9 1.5%   L10-14 2.0%   L15 3.0%
create or replace function public._clam_base_rate(p_level int)
returns numeric language sql immutable as $$
    select case when coalesce(p_level, 0) >= 15 then 0.03
                when coalesce(p_level, 0) >= 10 then 0.02
                when coalesce(p_level, 0) >= 5  then 0.015
                when coalesce(p_level, 0) >= 1  then 0.01
                else 0 end::numeric;
$$;

-- Black Pearl level needed to BUY into a stock (withdrawing is never gated).
--   Tokens + Benjamins L1, Horses + Market Inventory L5, Guild Stockpile L10.
create or replace function public._clam_stock_level(p_stock text)
returns int language sql immutable as $$
    select case p_stock when 'tokens' then 1 when 'benjamins' then 1
                        when 'horses' then 5 when 'market' then 5
                        when 'stockpile' then 10 else 99 end;
$$;

create or replace function public._clam_stocks()
returns text[] language sql immutable as $$
    select array['tokens','benjamins','horses','market','stockpile'];
$$;

-- Records the reported Black Pearl level (clamped 0..15, only ever rises).
create or replace function public._clam_note_level(p_account uuid, p_level int)
returns int language plpgsql security definer set search_path = public as $$
declare v int;
begin
    update public.accounts
    set clam_level = greatest(clam_level, greatest(0, least(coalesce(p_level, 0), 15)))
    where id = p_account
    returning clam_level into v;
    return coalesce(v, 0);
end;
$$;
revoke all on function public._clam_note_level(uuid, int) from anon, authenticated;

-- Current global count of one stock.
create or replace function public._clam_count(p_stock text)
returns numeric
language sql
stable
security definer
set search_path = public
as $$
    select case p_stock
        when 'tokens' then
            coalesce((select sum(token_balance) from public.accounts), 0)
          + coalesce((select sum(principal) from public.bank_token_investments where not claimed), 0)
          + coalesce((select sum(bank_balance) from public.guilds), 0)
          + coalesce((select sum(principal) from public.clam_positions), 0)
        when 'benjamins' then
            coalesce((select sum(benjamin_balance) from public.accounts), 0)
        when 'horses' then
            (select count(*) from public.horses where status = 'active')
        when 'market' then
            coalesce((select sum(quantity_remaining) from public.listings where status = 'active'), 0)
          + coalesce((select sum(quantity) from public.escrow), 0)
        when 'stockpile' then
            coalesce((select sum(amount) from public.guild_stockpile), 0)
        else 0
    end::numeric;
$$;
revoke all on function public._clam_count(text) from anon, authenticated;

create or replace function public._clam_total_invested()
returns bigint language sql stable security definer set search_path = public as $$
    select coalesce(sum(principal), 0)::bigint from public.clam_positions;
$$;
revoke all on function public._clam_total_invested() from anon, authenticated;

-- Global bonus % from total invested.
create or replace function public._clam_bonus_pct()
returns int language sql stable security definer set search_path = public as $$
    select case
        when t >= 100000000000 then 50
        when t >= 25000000000  then 35
        when t >= 5000000000   then 20
        when t >= 1000000000   then 10
        else 0 end
    from (select public._clam_total_invested() as t) s;
$$;
revoke all on function public._clam_bonus_pct() from anon, authenticated;

-- Count at a month boundary: snapshot it the first time anyone needs it.
create or replace function public._clam_month_count(p_month_end timestamptz, p_stock text)
returns numeric language plpgsql security definer set search_path = public as $$
declare v numeric;
begin
    select cnt into v from public.clam_month_counts where month_end = p_month_end and stock = p_stock;
    if v is null then
        v := public._clam_count(p_stock);
        insert into public.clam_month_counts (month_end, stock, cnt) values (p_month_end, p_stock, v)
        on conflict (month_end, stock) do nothing;
        select cnt into v from public.clam_month_counts where month_end = p_month_end and stock = p_stock;
    end if;
    return v;
end;
$$;
revoke all on function public._clam_month_count(timestamptz, text) from anon, authenticated;


-- ── Settle one position: pay finished months, accrue the current one ────────
-- Returns tokens paid. Caller holds the account row lock.
create or replace function public._clam_settle(p_account uuid, p_stock text)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
    p        public.clam_positions%rowtype;
    v_end    timestamptz;
    v_secs   numeric;
    v_idx    numeric;
    v_div    bigint;
    v_paid   bigint := 0;
    v_guard  int := 0;
    v_now    timestamptz := now();
    v_rate   numeric;
begin
    select * into p from public.clam_positions
    where account_id = p_account and stock = p_stock for update;
    if not found then return 0; end if;
    -- Paid at the player's highest known Black Pearl level (min L1 once invested).
    select public._clam_base_rate(greatest(1, clam_level)) into v_rate
    from public.accounts where id = p_account;

    loop
        v_end := p.month_start + interval '1 month';
        exit when v_end > v_now;
        v_guard := v_guard + 1;
        exit when v_guard > 120;   -- 10 years of catch-up max
        -- Finish this month's token-seconds.
        p.token_seconds := p.token_seconds
            + p.principal * greatest(0, extract(epoch from (v_end - greatest(p.accrued_at, p.month_start))));
        if p.token_seconds > 0 then
            v_secs := extract(epoch from (v_end - p.month_start));
            if p.entry_count > 0 then
                v_idx := greatest(0.5, least(2.0, public._clam_month_count(v_end, p_stock) / p.entry_count));
            else
                v_idx := 1.0;
            end if;
            v_div := floor(p.token_seconds / v_secs * v_rate * v_idx)::bigint;
            if v_div > 0 then
                v_paid := v_paid + v_div;
                insert into public.clam_dividends (account_id, stock, month_end, amount, idx)
                values (p_account, p_stock, v_end, v_div, round(v_idx, 3));
            end if;
        end if;
        p.month_start := v_end;
        p.accrued_at := v_end;
        p.token_seconds := 0;
    end loop;

    -- Accrue the current (unfinished) month up to now.
    p.token_seconds := p.token_seconds
        + p.principal * greatest(0, extract(epoch from (v_now - greatest(p.accrued_at, p.month_start))));
    p.accrued_at := v_now;

    update public.clam_positions
    set token_seconds = p.token_seconds, accrued_at = p.accrued_at, month_start = p.month_start
    where account_id = p_account and stock = p_stock;

    if v_paid > 0 then
        update public.accounts set token_balance = token_balance + v_paid where id = p_account;
        insert into public.token_ledger (account_id, delta, reason) values (p_account, v_paid, 'clam_dividend');
    end if;
    return v_paid;
end;
$$;
revoke all on function public._clam_settle(uuid, text) from anon, authenticated;


-- ── State JSON for a player (after settling) ────────────────────────────────
create or replace function public._clam_state(p_account uuid, p_paid bigint)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_total bigint := public._clam_total_invested();
    v_next  bigint;
    v_stocks json;
    v_level int := coalesce((select clam_level from public.accounts where id = p_account), 0);
    v_rate  numeric := public._clam_base_rate(greatest(1, v_level));
    v_month_secs numeric := extract(epoch from (
        (date_trunc('month', now() at time zone 'utc') + interval '1 month')
        - date_trunc('month', now() at time zone 'utc')));
begin
    v_next := case when v_total < 1000000000 then 1000000000
                   when v_total < 5000000000 then 5000000000
                   when v_total < 25000000000 then 25000000000
                   when v_total < 100000000000 then 100000000000
                   else null end;
    select json_agg(json_build_object(
        'stock', s,
        'unlock_level', public._clam_stock_level(s),
        'count', public._clam_count(s),
        'principal', coalesce(p.principal, 0),
        'entry_count', coalesce(p.entry_count, 0),
        'index', case when coalesce(p.entry_count, 0) > 0
                      then round(greatest(0.5, least(2.0, public._clam_count(s) / p.entry_count)), 3)
                      else 1.0 end,
        -- Estimated dividend for this month so far (current index).
        'month_so_far', case when coalesce(p.entry_count, 0) > 0 then
            floor(coalesce(p.token_seconds, 0) / v_month_secs * v_rate
                  * greatest(0.5, least(2.0, public._clam_count(s) / p.entry_count)))
            else 0 end
    ) order by array_position(public._clam_stocks(), s))
    into v_stocks
    from unnest(public._clam_stocks()) as s
    left join public.clam_positions p on p.account_id = p_account and p.stock = s;

    return json_build_object(
        'stocks', v_stocks,
        'clam_level', v_level,
        'base_rate_pct', v_rate * 100,
        'total_invested', v_total,
        'bonus_pct', public._clam_bonus_pct(),
        'next_threshold', v_next,
        'paid', p_paid,
        'balance', (select token_balance from public.accounts where id = p_account),
        'next_payout_at', extract(epoch from
            (date_trunc('month', now() at time zone 'utc') + interval '1 month') at time zone 'utc'),
        'recent_dividends', coalesce((
            select json_agg(json_build_object('stock', d.stock, 'amount', d.amount, 'idx', d.idx,
                'month_end', extract(epoch from d.month_end)) order by d.created_at desc)
            from (select * from public.clam_dividends where account_id = p_account
                  order by created_at desc limit 20) d), '[]'::json)
    );
end;
$$;
revoke all on function public._clam_state(uuid, bigint) from anon, authenticated;


-- ── clam_status: settle every position, return state ────────────────────────
create or replace function public.clam_status(p_device_hash text, p_level int)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_paid bigint := 0;
    s text;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    perform 1 from public.accounts where id = v_account for update;
    -- Note the level BEFORE settling, so a level-up raises the month being paid.
    perform public._clam_note_level(v_account, p_level);
    foreach s in array public._clam_stocks() loop
        v_paid := v_paid + public._clam_settle(v_account, s);
    end loop;
    return public._clam_state(v_account, v_paid);
end;
$$;
grant execute on function public.clam_status(text, int) to anon, authenticated;


-- ── clam_invest ─────────────────────────────────────────────────────────────
create or replace function public.clam_invest(
    p_device_hash text,
    p_stock       text,
    p_amount      bigint,
    p_level       int,
    p_active      boolean
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_balance bigint;
    v_paid    bigint := 0;
    v_count   numeric;
    p         public.clam_positions%rowtype;
    s         text;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if coalesce(p_level, 0) < 1 then return json_build_object('error', 'clam_locked'); end if;
    if not coalesce(p_active, false) then return json_build_object('error', 'clam_inactive'); end if;
    if not (p_stock = any(public._clam_stocks())) then return json_build_object('error', 'bad_stock'); end if;
    if p_amount is null or p_amount <= 0 then return json_build_object('error', 'bad_amount'); end if;

    select token_balance into v_balance from public.accounts where id = v_account for update;
    if public._clam_note_level(v_account, p_level) < public._clam_stock_level(p_stock) then
        return json_build_object('error', 'stock_locked');
    end if;
    if v_balance < p_amount then return json_build_object('error', 'insufficient_tokens'); end if;

    insert into public.clam_positions (account_id, stock) values (v_account, p_stock)
    on conflict (account_id, stock) do nothing;
    foreach s in array public._clam_stocks() loop
        v_paid := v_paid + public._clam_settle(v_account, s);
    end loop;

    v_count := public._clam_count(p_stock);
    select * into p from public.clam_positions where account_id = v_account and stock = p_stock for update;
    update public.clam_positions
    set principal = p.principal + p_amount,
        entry_count = case when p.principal + p_amount > 0
            then (p.principal * p.entry_count + p_amount * v_count) / (p.principal + p_amount)
            else v_count end
    where account_id = v_account and stock = p_stock;

    update public.accounts set token_balance = token_balance - p_amount where id = v_account;
    insert into public.token_ledger (account_id, delta, reason) values (v_account, -p_amount, 'clam_invest');

    return public._clam_state(v_account, v_paid);
end;
$$;
grant execute on function public.clam_invest(text, text, bigint, int, boolean) to anon, authenticated;


-- ── clam_withdraw (any time, exact principal back) ──────────────────────────
create or replace function public.clam_withdraw(
    p_device_hash text,
    p_stock       text,
    p_amount      bigint
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_paid    bigint := 0;
    v_have    bigint;
    s         text;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if not (p_stock = any(public._clam_stocks())) then return json_build_object('error', 'bad_stock'); end if;
    if p_amount is null or p_amount <= 0 then return json_build_object('error', 'bad_amount'); end if;

    perform 1 from public.accounts where id = v_account for update;
    foreach s in array public._clam_stocks() loop
        v_paid := v_paid + public._clam_settle(v_account, s);
    end loop;

    select principal into v_have from public.clam_positions
    where account_id = v_account and stock = p_stock for update;
    if coalesce(v_have, 0) < p_amount then return json_build_object('error', 'not_enough_invested'); end if;

    -- Token-seconds already earned this month stay (pro-rated dividend).
    update public.clam_positions set principal = principal - p_amount
    where account_id = v_account and stock = p_stock;
    update public.accounts set token_balance = token_balance + p_amount where id = v_account;
    insert into public.token_ledger (account_id, delta, reason) values (v_account, p_amount, 'clam_withdraw');

    return public._clam_state(v_account, v_paid);
end;
$$;
grant execute on function public.clam_withdraw(text, text, bigint) to anon, authenticated;


-- ── Benjamin retune + Clam bonus ────────────────────────────────────────────
-- Print rate: round(2^(level/2)) per hour x (1 + Clam bonus).
create or replace function public._money_gun_rate_per_hour(p_level int)
returns bigint
language sql
stable
security definer
set search_path = public
as $$
    select greatest(1, round(
        power(2::numeric, greatest(least(coalesce(p_level, 0), 10), 0) / 2.0)
        * (1 + public._clam_bonus_pct() / 100.0)))::bigint;
$$;

create or replace function public._money_gun_cap(p_level int)
returns bigint
language sql
stable
security definer
set search_path = public
as $$
    select public._money_gun_rate_per_hour(p_level) * 48::bigint;
$$;

-- Rush: 5 minutes per Benjamin (was 10).
create or replace function public._rush_seconds_per_benjamin()
returns int
language sql
immutable
as $$
    select 300;
$$;
revoke all on function public._rush_seconds_per_benjamin() from anon, authenticated;


-- ── Clam bonus on horse cup prizes ──────────────────────────────────────────
-- When a cup prize is first recorded on an entry, raise it by the bonus.
create or replace function public._clam_race_prize_bonus()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_pct int;
begin
    if coalesce(old.prize_coins, 0) = 0 and coalesce(new.prize_coins, 0) > 0 then
        v_pct := public._clam_bonus_pct();
        if v_pct > 0 then
            new.prize_coins := floor(new.prize_coins * (1 + v_pct / 100.0))::bigint;
        end if;
    end if;
    return new;
end;
$$;

drop trigger if exists race_entries_clam_bonus on public.race_entries;
create trigger race_entries_clam_bonus
    before update of prize_coins on public.race_entries
    for each row execute function public._clam_race_prize_bonus();
