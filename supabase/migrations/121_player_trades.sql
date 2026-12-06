-- ============================================================================
-- Migration 121: Player-to-player Trades (The Crowd)
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace).
--
-- Items only (no coins / tokens). Uses its OWN tables — it never touches the
-- marketplace `escrow` table, so trade items and market purchases can't mix.
--
--   trades           one row per trade between two accounts
--   trade_items      items currently placed in a trade, per side (held by the
--                    server while the trade is open)
--   trade_claims     items waiting to be collected into a player's game:
--                    the other side's items after a completed trade, or your
--                    own items after you take them back / the trade is cancelled
--
-- Flow:
--   * trade_open(partner)       -> new open trade (max 5 open per player);
--                                  reuses an already-open trade with that player
--   * trade_add_item / trade_remove_item
--        The client removes the item locally only AFTER add succeeds.
--        Removing sends the item to YOUR trade_claims.
--        Any item change bumps `version` and clears BOTH accepts.
--   * trade_set_accept(version, accept)
--        Accepting must quote the current version (no bait-and-switch).
--        When both sides have accepted, the trade completes atomically: each
--        side's items go to the OTHER player's trade_claims.
--   * trade_cancel              -> every item goes back to its owner's claims
--   * trade_list                -> your open trades (with both sides' items)
--   * trade_claim_peek(supported) -> lists your claims (only keys this build
--                                    understands; others stay for later)
--   * trade_claim_ack(items)      -> removes the claims the game actually added
--                                    (two-phase, so a failed add is never lost)
--
-- Errors: account_not_found, partner_not_found, self_trade, too_many_trades,
--         partner_too_many_trades, not_found, not_open, untradeable, bad_item,
--         bad_qty, not_enough_in_trade, version_changed
-- ============================================================================

create table if not exists public.trades (
    id                  uuid        primary key default gen_random_uuid(),
    initiator_id        uuid        not null references public.accounts(id) on delete cascade,
    partner_id          uuid        not null references public.accounts(id) on delete cascade,
    status              text        not null default 'open',   -- open | completed | cancelled
    version             int         not null default 0,
    initiator_accepted  boolean     not null default false,
    partner_accepted    boolean     not null default false,
    created_at          timestamptz not null default now(),
    updated_at          timestamptz not null default now(),
    closed_at           timestamptz,
    closed_by           uuid
);
alter table public.trades enable row level security;  -- functions only
create index if not exists trades_open_initiator on public.trades (initiator_id) where status = 'open';
create index if not exists trades_open_partner   on public.trades (partner_id)   where status = 'open';

create table if not exists public.trade_items (
    trade_id    uuid   not null references public.trades(id) on delete cascade,
    account_id  uuid   not null references public.accounts(id) on delete cascade,
    item_key    text   not null,
    quantity    bigint not null check (quantity > 0),
    primary key (trade_id, account_id, item_key)
);
alter table public.trade_items enable row level security;

create table if not exists public.trade_claims (
    account_id  uuid   not null references public.accounts(id) on delete cascade,
    item_key    text   not null,
    quantity    bigint not null check (quantity > 0),
    primary key (account_id, item_key)
);
alter table public.trade_claims enable row level security;


-- ── Helpers ─────────────────────────────────────────────────────────────────
create or replace function public._trade_account(p_device_hash text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
    select id from public.accounts where device_hash = p_device_hash;
$$;

create or replace function public._trade_open_count(p_account uuid)
returns int
language sql
stable
security definer
set search_path = public
as $$
    select count(*)::int from public.trades
    where status = 'open' and (initiator_id = p_account or partner_id = p_account);
$$;

create or replace function public._trade_claim_add(p_account uuid, p_item_key text, p_qty bigint)
returns void
language sql
security definer
set search_path = public
as $$
    insert into public.trade_claims (account_id, item_key, quantity)
    values (p_account, p_item_key, p_qty)
    on conflict (account_id, item_key)
    do update set quantity = public.trade_claims.quantity + excluded.quantity;
$$;

-- Item key must look like "category:id" and not be on the untradeable list.
create or replace function public._trade_key_ok(p_item_key text)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
begin
    if p_item_key is null or p_item_key !~ '^[a-z_]+:[A-Za-z0-9_]+$' or length(p_item_key) > 64 then
        return 'bad_item';
    end if;
    if exists (select 1 from public.untradeable_items where item_key = p_item_key) then
        return 'untradeable';
    end if;
    return null;
end;
$$;

-- One trade as JSON from the viewpoint of p_me.
create or replace function public._trade_json(p_trade public.trades, p_me uuid)
returns json
language sql
stable
security definer
set search_path = public
as $$
    select json_build_object(
        'id',             p_trade.id,
        'status',         p_trade.status,
        'version',        p_trade.version,
        'i_started',      p_trade.initiator_id = p_me,
        'partner_id',     case when p_trade.initiator_id = p_me then p_trade.partner_id else p_trade.initiator_id end,
        'partner_name',   (select username from public.accounts
                           where id = case when p_trade.initiator_id = p_me then p_trade.partner_id else p_trade.initiator_id end),
        'my_accepted',    case when p_trade.initiator_id = p_me then p_trade.initiator_accepted else p_trade.partner_accepted end,
        'their_accepted', case when p_trade.initiator_id = p_me then p_trade.partner_accepted else p_trade.initiator_accepted end,
        'my_items',       coalesce((select json_agg(json_build_object('key', item_key, 'qty', quantity) order by item_key)
                                    from public.trade_items where trade_id = p_trade.id and account_id = p_me), '[]'::json),
        'their_items',    coalesce((select json_agg(json_build_object('key', item_key, 'qty', quantity) order by item_key)
                                    from public.trade_items where trade_id = p_trade.id and account_id <> p_me), '[]'::json),
        'created_at',     p_trade.created_at,
        'updated_at',     p_trade.updated_at
    );
$$;

-- Loads an OPEN trade the caller is part of, locked for update. Returns the
-- error code (or null) via OUT-style pattern used by callers.
create or replace function public._trade_lock(p_trade_id uuid, p_me uuid)
returns public.trades
language plpgsql
security definer
set search_path = public
as $$
declare
    v_t public.trades;
begin
    select * into v_t from public.trades
    where id = p_trade_id and (initiator_id = p_me or partner_id = p_me)
    for update;
    return v_t;
end;
$$;


-- ── trade_open ──────────────────────────────────────────────────────────────
create or replace function public.trade_open(p_device_hash text, p_partner_id uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me    uuid := public._trade_account(p_device_hash);
    v_t     public.trades;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    if p_partner_id is null or not exists (select 1 from public.accounts where id = p_partner_id) then
        return json_build_object('error', 'partner_not_found');
    end if;
    if p_partner_id = v_me then
        return json_build_object('error', 'self_trade');
    end if;

    -- Reuse an open trade with this player if there already is one.
    select * into v_t from public.trades
    where status = 'open'
      and ((initiator_id = v_me and partner_id = p_partner_id)
        or (initiator_id = p_partner_id and partner_id = v_me))
    limit 1;
    if found then
        return json_build_object('trade', public._trade_json(v_t, v_me), 'existing', true);
    end if;

    if public._trade_open_count(v_me) >= 5 then
        return json_build_object('error', 'too_many_trades');
    end if;
    if public._trade_open_count(p_partner_id) >= 5 then
        return json_build_object('error', 'partner_too_many_trades');
    end if;

    insert into public.trades (initiator_id, partner_id)
    values (v_me, p_partner_id)
    returning * into v_t;
    return json_build_object('trade', public._trade_json(v_t, v_me), 'existing', false);
end;
$$;


-- ── trade_list ──────────────────────────────────────────────────────────────
create or replace function public.trade_list(p_device_hash text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me   uuid := public._trade_account(p_device_hash);
    v_rows json;
    v_claims int;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    select coalesce(json_agg(public._trade_json(t, v_me) order by t.updated_at desc), '[]'::json)
    into v_rows
    from public.trades t
    where t.status = 'open' and (t.initiator_id = v_me or t.partner_id = v_me);
    select count(*)::int into v_claims from public.trade_claims where account_id = v_me;
    return json_build_object('trades', v_rows, 'claims_waiting', v_claims);
end;
$$;


-- ── trade_add_item ──────────────────────────────────────────────────────────
create or replace function public.trade_add_item(
    p_device_hash text, p_trade_id uuid, p_item_key text, p_qty bigint)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me  uuid := public._trade_account(p_device_hash);
    v_t   public.trades;
    v_err text;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    if p_qty is null or p_qty <= 0 or p_qty > 1000000000000 then
        return json_build_object('error', 'bad_qty');
    end if;
    v_err := public._trade_key_ok(p_item_key);
    if v_err is not null then
        return json_build_object('error', v_err);
    end if;
    v_t := public._trade_lock(p_trade_id, v_me);
    if v_t.id is null then
        return json_build_object('error', 'not_found');
    end if;
    if v_t.status <> 'open' then
        return json_build_object('error', 'not_open');
    end if;

    insert into public.trade_items (trade_id, account_id, item_key, quantity)
    values (v_t.id, v_me, p_item_key, p_qty)
    on conflict (trade_id, account_id, item_key)
    do update set quantity = public.trade_items.quantity + excluded.quantity;

    update public.trades
    set version = version + 1, initiator_accepted = false, partner_accepted = false, updated_at = now()
    where id = v_t.id
    returning * into v_t;
    return json_build_object('trade', public._trade_json(v_t, v_me));
end;
$$;


-- ── trade_remove_item ───────────────────────────────────────────────────────
-- Takes back up to p_qty of one of YOUR items; it goes to your trade_claims.
create or replace function public.trade_remove_item(
    p_device_hash text, p_trade_id uuid, p_item_key text, p_qty bigint)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me   uuid := public._trade_account(p_device_hash);
    v_t    public.trades;
    v_have bigint;
    v_take bigint;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    if p_qty is null or p_qty <= 0 then
        return json_build_object('error', 'bad_qty');
    end if;
    v_t := public._trade_lock(p_trade_id, v_me);
    if v_t.id is null then
        return json_build_object('error', 'not_found');
    end if;
    if v_t.status <> 'open' then
        return json_build_object('error', 'not_open');
    end if;
    select quantity into v_have from public.trade_items
    where trade_id = v_t.id and account_id = v_me and item_key = p_item_key
    for update;
    if v_have is null then
        return json_build_object('error', 'not_enough_in_trade');
    end if;
    v_take := least(v_have, p_qty);
    if v_take >= v_have then
        delete from public.trade_items where trade_id = v_t.id and account_id = v_me and item_key = p_item_key;
    else
        update public.trade_items set quantity = quantity - v_take
        where trade_id = v_t.id and account_id = v_me and item_key = p_item_key;
    end if;
    perform public._trade_claim_add(v_me, p_item_key, v_take);

    update public.trades
    set version = version + 1, initiator_accepted = false, partner_accepted = false, updated_at = now()
    where id = v_t.id
    returning * into v_t;
    return json_build_object('trade', public._trade_json(v_t, v_me), 'returned', v_take);
end;
$$;


-- ── trade_set_accept ────────────────────────────────────────────────────────
create or replace function public.trade_set_accept(
    p_device_hash text, p_trade_id uuid, p_version int, p_accept boolean)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me   uuid := public._trade_account(p_device_hash);
    v_t    public.trades;
    r      record;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    v_t := public._trade_lock(p_trade_id, v_me);
    if v_t.id is null then
        return json_build_object('error', 'not_found');
    end if;
    if v_t.status <> 'open' then
        return json_build_object('error', 'not_open');
    end if;
    if coalesce(p_accept, false) and p_version is distinct from v_t.version then
        return json_build_object('error', 'version_changed', 'trade', public._trade_json(v_t, v_me));
    end if;

    if v_t.initiator_id = v_me then
        update public.trades set initiator_accepted = coalesce(p_accept, false), updated_at = now()
        where id = v_t.id returning * into v_t;
    else
        update public.trades set partner_accepted = coalesce(p_accept, false), updated_at = now()
        where id = v_t.id returning * into v_t;
    end if;

    -- Both accepted: complete. Each side's items go to the OTHER player's claims.
    if v_t.initiator_accepted and v_t.partner_accepted then
        for r in select account_id, item_key, quantity from public.trade_items where trade_id = v_t.id loop
            perform public._trade_claim_add(
                case when r.account_id = v_t.initiator_id then v_t.partner_id else v_t.initiator_id end,
                r.item_key, r.quantity);
        end loop;
        delete from public.trade_items where trade_id = v_t.id;
        update public.trades set status = 'completed', closed_at = now(), closed_by = v_me, updated_at = now()
        where id = v_t.id returning * into v_t;
        return json_build_object('trade', public._trade_json(v_t, v_me), 'completed', true);
    end if;
    return json_build_object('trade', public._trade_json(v_t, v_me), 'completed', false);
end;
$$;


-- ── trade_cancel ────────────────────────────────────────────────────────────
-- Either player may cancel. Every item goes back to its owner's claims.
create or replace function public.trade_cancel(p_device_hash text, p_trade_id uuid)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me uuid := public._trade_account(p_device_hash);
    v_t  public.trades;
    r    record;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    v_t := public._trade_lock(p_trade_id, v_me);
    if v_t.id is null then
        return json_build_object('error', 'not_found');
    end if;
    if v_t.status <> 'open' then
        return json_build_object('error', 'not_open');
    end if;
    for r in select account_id, item_key, quantity from public.trade_items where trade_id = v_t.id loop
        perform public._trade_claim_add(r.account_id, r.item_key, r.quantity);
    end loop;
    delete from public.trade_items where trade_id = v_t.id;
    update public.trades set status = 'cancelled', closed_at = now(), closed_by = v_me, updated_at = now()
    where id = v_t.id;
    return json_build_object('ok', true);
end;
$$;


-- ── Claiming (two-phase, so nothing is lost) ────────────────────────────────
-- 1. trade_claim_peek: lists your waiting items (deletes nothing). Only keys in
--    p_supported_keys are listed; anything else waits for a newer game build.
-- 2. The game adds them to the local save.
-- 3. trade_claim_ack: removes exactly what the game applied. Anything the game
--    couldn't apply is simply not acked and stays waiting.
create or replace function public.trade_claim_peek(p_device_hash text, p_supported_keys text[])
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me    uuid := public._trade_account(p_device_hash);
    v_items json;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    select coalesce(json_agg(json_build_object('key', item_key, 'qty', quantity) order by item_key), '[]'::json)
    into v_items
    from public.trade_claims
    where account_id = v_me
      and (p_supported_keys is null or item_key = any(p_supported_keys));
    return json_build_object('items', v_items);
end;
$$;

-- p_items: [{ "key": "...", "qty": n }, ...]. Subtracts at most what's waiting.
create or replace function public.trade_claim_ack(p_device_hash text, p_items jsonb)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_me  uuid := public._trade_account(p_device_hash);
    e     jsonb;
    v_key text;
    v_qty bigint;
begin
    if v_me is null then
        return json_build_object('error', 'account_not_found');
    end if;
    if p_items is null or jsonb_typeof(p_items) <> 'array' then
        return json_build_object('ok', true);
    end if;
    for e in select * from jsonb_array_elements(p_items) loop
        v_key := e->>'key';
        v_qty := coalesce((e->>'qty')::bigint, 0);
        if v_key is null or v_qty <= 0 then
            continue;
        end if;
        -- (quantity must stay > 0, so delete when fully acked, else subtract)
        delete from public.trade_claims
        where account_id = v_me and item_key = v_key and quantity <= v_qty;
        update public.trade_claims set quantity = quantity - v_qty
        where account_id = v_me and item_key = v_key and quantity > v_qty;
    end loop;
    return json_build_object('ok', true);
end;
$$;


-- ── Grants ──────────────────────────────────────────────────────────────────
revoke all on function public._trade_account(text)                    from anon, authenticated;
revoke all on function public._trade_open_count(uuid)                 from anon, authenticated;
revoke all on function public._trade_claim_add(uuid, text, bigint)    from anon, authenticated;
revoke all on function public._trade_key_ok(text)                     from anon, authenticated;
revoke all on function public._trade_json(public.trades, uuid)        from anon, authenticated;
revoke all on function public._trade_lock(uuid, uuid)                 from anon, authenticated;
grant execute on function public.trade_open(text, uuid)                       to anon, authenticated;
grant execute on function public.trade_list(text)                             to anon, authenticated;
grant execute on function public.trade_add_item(text, uuid, text, bigint)     to anon, authenticated;
grant execute on function public.trade_remove_item(text, uuid, text, bigint)  to anon, authenticated;
grant execute on function public.trade_set_accept(text, uuid, int, boolean)   to anon, authenticated;
grant execute on function public.trade_cancel(text, uuid)                     to anon, authenticated;
grant execute on function public.trade_claim_peek(text, text[])               to anon, authenticated;
grant execute on function public.trade_claim_ack(text, jsonb)                 to anon, authenticated;
