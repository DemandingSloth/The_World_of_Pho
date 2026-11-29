-- ============================================================================
-- Migration 114: Lucky's Lucky Loot — prize machines + Play Tokens
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace / on conflict).
--
-- Three prize machines unlocked through the Lucky's Lucky Loot business:
--   wheel   — 12 spaces, every other one a prize (6 admin-set slots, 0..5).
--             Prizes are UNLIMITED. Every space equally likely (50% win).
--   claw    — limited stock loaded by the admin. The client reports whether the
--             timing hit; the server takes the token and hands out the targeted
--             prize if it still has stock.
--   gumball — limited stock loaded by the admin. Every play wins: one in-stock
--             prize entry is picked uniformly at random (no weighting).
--
-- Each play costs 1 Play Token. Play Tokens are a server-side currency that
-- accrues continuously at a rate the client reports from its (local) Lucky
-- business level: 0 (inactive) .. 50 per day. Offline accrual is capped at
-- 48 hours per sync. No cap on the balance.
--
-- Prizes are an item key (ItemKeyRegistry, e.g. 'fruit:coconut',
-- 'item:emerald_necklace') or 'coins', plus a quantity per win. They are
-- CREATED by the server (nothing comes out of the admin's inventory). Wins are
-- recorded as unclaimed rows; the client grants them locally exactly once and
-- then marks them claimed.
--
-- ADMIN: only accounts in lucky_admins can edit prizes. This migration seeds it
-- with the account whose username is 'Slothy' (case-insensitive), by ACCOUNT ID,
-- so a later rename / copycat name can't change who is admin. The Slothy account
-- MUST exist before running this: if it doesn't, the final block raises an error
-- and the SQL editor rolls the whole migration back. Create it, then re-run.
--
-- RPCs (all take p_device_hash first):
--   lucky_is_admin()                                   -> { is_admin }
--   lucky_get_prizes(machine)                          -> { prizes:[...] }
--   lucky_sync_tokens(rate_per_day)                    -> { balance }
--   lucky_play(machine, rate_per_day, claw_prize_id, claw_hit)
--        -> { balance, won, space?, win:{id,item_key,qty}? }
--   lucky_get_unclaimed()                              -> { wins:[...] }
--   lucky_mark_claimed(win_ids uuid[])                 -> { claimed }
--   lucky_admin_upsert_prize(machine, prize_id, item_key, qty_per_win, stock, slot)
--   lucky_admin_remove_prize(prize_id)
-- Errors: account_not_found, not_admin, bad_machine, bad_item, bad_qty,
--         bad_stock, bad_slot, prize_not_found, no_tokens, shop_inactive,
--         machine_empty, prize_gone
-- ============================================================================


-- ── Tables ──────────────────────────────────────────────────────────────────

create table if not exists public.lucky_admins (
    account_id uuid primary key references public.accounts(id) on delete cascade,
    created_at timestamptz not null default now()
);
alter table public.lucky_admins enable row level security;   -- no client policies

create table if not exists public.lucky_prizes (
    id          uuid        primary key default gen_random_uuid(),
    machine     text        not null check (machine in ('wheel', 'claw', 'gumball')),
    item_key    text        not null,
    qty_per_win bigint      not null check (qty_per_win > 0),
    stock       int,                    -- null = unlimited (wheel); >= 0 otherwise
    slot        int,                    -- wheel prize slot 0..5; null otherwise
    created_at  timestamptz not null default now(),
    updated_at  timestamptz not null default now()
);
alter table public.lucky_prizes enable row level security;   -- no client policies
create unique index if not exists lucky_prizes_wheel_slot
    on public.lucky_prizes (slot) where machine = 'wheel';
create index if not exists lucky_prizes_machine on public.lucky_prizes (machine);

create table if not exists public.lucky_tokens (
    account_id   uuid             primary key references public.accounts(id) on delete cascade,
    balance      bigint           not null default 0,
    carry        double precision not null default 0,   -- fractional token carried over
    last_sync_ts double precision                       -- unix seconds; null = never synced
);
alter table public.lucky_tokens enable row level security;   -- no client policies

create table if not exists public.lucky_wins (
    id         uuid        primary key default gen_random_uuid(),
    account_id uuid        not null references public.accounts(id) on delete cascade,
    machine    text        not null,
    item_key   text        not null,
    qty        bigint      not null,
    claimed    boolean     not null default false,
    created_at timestamptz not null default now()
);
alter table public.lucky_wins enable row level security;     -- no client policies
create index if not exists lucky_wins_unclaimed
    on public.lucky_wins (account_id) where not claimed;


-- ── Internal helpers ────────────────────────────────────────────────────────

create or replace function public._lucky_is_admin(p_account uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
    select exists (select 1 from public.lucky_admins where account_id = p_account);
$$;
revoke all on function public._lucky_is_admin(uuid) from anon, authenticated;

-- Accrues tokens for an account at p_rate_per_day (clamped 0..50) and returns
-- the locked lucky_tokens row. Elapsed time per sync is capped at 48 hours.
-- A rate of 0 (shop inactive) advances the clock without earning, so inactive
-- time never counts toward later accrual.
create or replace function public._lucky_accrue(p_account uuid, p_rate_per_day int)
returns public.lucky_tokens
language plpgsql
security definer
set search_path = public
as $$
declare
    v_row     public.lucky_tokens%rowtype;
    v_now     double precision := extract(epoch from now());
    v_rate    int := greatest(0, least(coalesce(p_rate_per_day, 0), 50));
    v_elapsed double precision;
    v_earned  double precision;
    v_whole   bigint;
begin
    insert into public.lucky_tokens (account_id) values (p_account)
    on conflict (account_id) do nothing;

    select * into v_row from public.lucky_tokens
    where account_id = p_account for update;

    if v_row.last_sync_ts is null or v_row.last_sync_ts > v_now then
        update public.lucky_tokens set last_sync_ts = v_now
        where account_id = p_account
        returning * into v_row;
        return v_row;
    end if;

    v_elapsed := least(v_now - v_row.last_sync_ts, 48 * 3600);
    v_earned  := v_row.carry + v_elapsed * v_rate / 86400.0;
    v_whole   := floor(v_earned)::bigint;

    update public.lucky_tokens
    set balance      = balance + v_whole,
        carry        = case when v_rate > 0 then v_earned - v_whole else carry end,
        last_sync_ts = v_now
    where account_id = p_account
    returning * into v_row;
    return v_row;
end;
$$;
revoke all on function public._lucky_accrue(uuid, int) from anon, authenticated;

-- Item keys look like "category:id"; 'coins' is the one bare key.
create or replace function public._lucky_valid_item_key(p_key text)
returns boolean
language sql
immutable
as $$
    select p_key is not null
       and length(p_key) <= 80
       and (p_key = 'coins' or p_key ~ '^[a-z_]+:[A-Za-z0-9_]+$');
$$;
revoke all on function public._lucky_valid_item_key(text) from anon, authenticated;


-- ── Public: admin check ─────────────────────────────────────────────────────

create or replace function public.lucky_is_admin(p_device_hash text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    return json_build_object('is_admin', public._lucky_is_admin(v_account));
end;
$$;
grant execute on function public.lucky_is_admin(text) to anon, authenticated;


-- ── Public: prize list (anyone) ─────────────────────────────────────────────
-- Wheel: all configured slots. Claw/gumball: entries with stock > 0 (admins
-- also see empty entries so they can restock them).

create or replace function public.lucky_get_prizes(p_device_hash text, p_machine text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_admin   boolean;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if p_machine not in ('wheel', 'claw', 'gumball') then
        return json_build_object('error', 'bad_machine');
    end if;
    v_admin := public._lucky_is_admin(v_account);

    return json_build_object('prizes', coalesce((
        select json_agg(json_build_object(
                   'id', p.id, 'item_key', p.item_key, 'qty_per_win', p.qty_per_win,
                   'stock', p.stock, 'slot', p.slot)
               order by p.slot nulls last, p.created_at)
        from public.lucky_prizes p
        where p.machine = p_machine
          and (p_machine = 'wheel' or v_admin or coalesce(p.stock, 0) > 0)
    ), '[]'::json));
end;
$$;
grant execute on function public.lucky_get_prizes(text, text) to anon, authenticated;


-- ── Public: token sync ──────────────────────────────────────────────────────

create or replace function public.lucky_sync_tokens(p_device_hash text, p_rate_per_day int)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_row     public.lucky_tokens%rowtype;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    v_row := public._lucky_accrue(v_account, p_rate_per_day);
    return json_build_object('balance', v_row.balance);
end;
$$;
grant execute on function public.lucky_sync_tokens(text, int) to anon, authenticated;


-- ── Public: play a machine ──────────────────────────────────────────────────

create or replace function public.lucky_play(
    p_device_hash   text,
    p_machine       text,
    p_rate_per_day  int,
    p_claw_prize_id uuid    default null,
    p_claw_hit      boolean default false
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_tok     public.lucky_tokens%rowtype;
    v_prize   public.lucky_prizes%rowtype;
    v_space   int := null;
    v_win_id  uuid;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if p_machine not in ('wheel', 'claw', 'gumball') then
        return json_build_object('error', 'bad_machine');
    end if;
    -- Machines only work while the Lucky business is active or maxed; the
    -- client reports a rate of 0 when it isn't.
    if coalesce(p_rate_per_day, 0) <= 0 then
        return json_build_object('error', 'shop_inactive');
    end if;

    v_tok := public._lucky_accrue(v_account, p_rate_per_day);   -- locks the row
    if v_tok.balance < 1 then
        return json_build_object('error', 'no_tokens', 'balance', v_tok.balance);
    end if;

    if p_machine = 'wheel' then
        v_space := floor(random() * 12)::int;                    -- 0..11
        if v_space % 2 = 0 then
            select * into v_prize from public.lucky_prizes
            where machine = 'wheel' and slot = v_space / 2;
        end if;

    elsif p_machine = 'gumball' then
        select * into v_prize from public.lucky_prizes
        where machine = 'gumball' and stock > 0
        order by random()
        limit 1
        for update skip locked;
        if v_prize.id is null then
            return json_build_object('error', 'machine_empty', 'balance', v_tok.balance);
        end if;
        update public.lucky_prizes set stock = stock - 1, updated_at = now()
        where id = v_prize.id;

    else  -- claw
        if not exists (select 1 from public.lucky_prizes where machine = 'claw' and stock > 0) then
            return json_build_object('error', 'machine_empty', 'balance', v_tok.balance);
        end if;
        if p_claw_hit and p_claw_prize_id is not null then
            select * into v_prize from public.lucky_prizes
            where id = p_claw_prize_id and machine = 'claw'
            for update;
            if v_prize.id is null or coalesce(v_prize.stock, 0) <= 0 then
                -- Someone else just grabbed the last one; don't charge a token.
                return json_build_object('error', 'prize_gone', 'balance', v_tok.balance);
            end if;
            update public.lucky_prizes set stock = stock - 1, updated_at = now()
            where id = v_prize.id;
        end if;
    end if;

    -- Charge the token.
    update public.lucky_tokens set balance = balance - 1
    where account_id = v_account
    returning * into v_tok;

    if v_prize.id is null then
        return json_build_object('won', false, 'space', v_space, 'balance', v_tok.balance);
    end if;

    insert into public.lucky_wins (account_id, machine, item_key, qty)
    values (v_account, p_machine, v_prize.item_key, v_prize.qty_per_win)
    returning id into v_win_id;

    return json_build_object(
        'won', true, 'space', v_space, 'balance', v_tok.balance,
        'win', json_build_object('id', v_win_id, 'item_key', v_prize.item_key,
                                 'qty', v_prize.qty_per_win));
end;
$$;
grant execute on function public.lucky_play(text, text, int, uuid, boolean) to anon, authenticated;


-- ── Public: wins (claim exactly once) ───────────────────────────────────────

create or replace function public.lucky_get_unclaimed(p_device_hash text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    return json_build_object('wins', coalesce((
        select json_agg(json_build_object('id', w.id, 'machine', w.machine,
                                          'item_key', w.item_key, 'qty', w.qty)
                        order by w.created_at)
        from public.lucky_wins w
        where w.account_id = v_account and not w.claimed
    ), '[]'::json));
end;
$$;
grant execute on function public.lucky_get_unclaimed(text) to anon, authenticated;

create or replace function public.lucky_mark_claimed(p_device_hash text, p_win_ids uuid[])
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_count   int;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    update public.lucky_wins set claimed = true
    where account_id = v_account and id = any(coalesce(p_win_ids, array[]::uuid[]))
      and not claimed;
    get diagnostics v_count = row_count;
    return json_build_object('claimed', v_count);
end;
$$;
grant execute on function public.lucky_mark_claimed(text, uuid[]) to anon, authenticated;


-- ── Admin: add / edit / remove prizes ───────────────────────────────────────
-- p_prize_id null = add a new prize. Wheel: p_slot 0..5 required, stock
-- ignored (unlimited); an existing prize in that slot is replaced.
-- Claw/gumball: p_stock >= 0 required (set to restock), slot ignored.

create or replace function public.lucky_admin_upsert_prize(
    p_device_hash text,
    p_machine     text,
    p_prize_id    uuid,
    p_item_key    text,
    p_qty_per_win bigint,
    p_stock       int,
    p_slot        int
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_id      uuid;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if not public._lucky_is_admin(v_account) then return json_build_object('error', 'not_admin'); end if;
    if p_machine not in ('wheel', 'claw', 'gumball') then return json_build_object('error', 'bad_machine'); end if;
    if not public._lucky_valid_item_key(p_item_key) then return json_build_object('error', 'bad_item'); end if;
    if p_qty_per_win is null or p_qty_per_win <= 0 or p_qty_per_win > 1000000000000 then
        return json_build_object('error', 'bad_qty');
    end if;

    if p_machine = 'wheel' then
        if p_slot is null or p_slot < 0 or p_slot > 5 then return json_build_object('error', 'bad_slot'); end if;
        -- One prize per wheel slot: replace whatever is there.
        delete from public.lucky_prizes
        where machine = 'wheel' and slot = p_slot and id is distinct from p_prize_id;
    else
        if p_stock is null or p_stock < 0 or p_stock > 1000000 then return json_build_object('error', 'bad_stock'); end if;
    end if;

    if p_prize_id is null then
        insert into public.lucky_prizes (machine, item_key, qty_per_win, stock, slot)
        values (p_machine, p_item_key, p_qty_per_win,
                case when p_machine = 'wheel' then null else p_stock end,
                case when p_machine = 'wheel' then p_slot else null end)
        returning id into v_id;
    else
        update public.lucky_prizes
        set item_key    = p_item_key,
            qty_per_win = p_qty_per_win,
            stock       = case when p_machine = 'wheel' then null else p_stock end,
            slot        = case when p_machine = 'wheel' then p_slot else null end,
            updated_at  = now()
        where id = p_prize_id and machine = p_machine
        returning id into v_id;
        if v_id is null then return json_build_object('error', 'prize_not_found'); end if;
    end if;

    return json_build_object('ok', true, 'id', v_id);
end;
$$;
grant execute on function public.lucky_admin_upsert_prize(text, text, uuid, text, bigint, int, int) to anon, authenticated;

create or replace function public.lucky_admin_remove_prize(p_device_hash text, p_prize_id uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if not public._lucky_is_admin(v_account) then return json_build_object('error', 'not_admin'); end if;
    delete from public.lucky_prizes where id = p_prize_id;
    if not found then return json_build_object('error', 'prize_not_found'); end if;
    return json_build_object('ok', true);
end;
$$;
grant execute on function public.lucky_admin_remove_prize(text, uuid) to anon, authenticated;


-- ── Seed the admin (by account id, looked up from the username once) ────────

do $$
declare
    v_id uuid;
begin
    select id into v_id from public.accounts where lower(username) = 'slothy' limit 1;
    if v_id is null then
        raise exception 'Migration 114: no account named Slothy found. Create it, then re-run this migration.';
    end if;
    insert into public.lucky_admins (account_id) values (v_id)
    on conflict (account_id) do nothing;
end;
$$;
