-- ============================================================================
-- Migration 118: Bank of Pho — Token Investments (Business Extras)
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace).
--
-- Marketplace-token investments for the Bank of Pho extra (unlocks at Bank
-- level 5). Coin investments live on the device (coins are local); TOKEN
-- investments must be server-side because tokens are.
--
-- Rules (mirrored by the client, enforced here):
--   * Locked until maturity (no early withdrawal). Month = 30 days.
--   * Terms: 1, 3 or 6 months. Term bonus x1.0 / x1.1 / x1.25.
--   * Monthly rate % = 0.02 + luck ramp (0.0 .. 2.0 in 0.1 steps over luck
--     1..20) + bank level bonus (+0.5 at L10, +1.0 at L15).
--     Total % = monthly % x months x term bonus. Locked at start.
--   * Token cap per investment: L5 100,000 / L10 100,000,000 / L15 1,000,000,000.
--   * Max token investments running: L5 3 / L10 5 / L15 12 (the client also
--     counts coin investments toward the combined limit).
--   * Investing and claiming require the Bank to be active (slotted or maxed);
--     running investments keep maturing when it isn't.
-- The client REPORTS luck, bank level and active state (local business data,
-- same trust model as horse prestige / Lucky token rate); the server clamps
-- them and computes rate + payout itself.
--
-- RPCs:
--   bank_token_invest(device_hash, amount, months, bank_level, luck, active)
--        -> { investment:{...}, balance }
--   bank_token_list(device_hash)   -> { investments:[...] }   (unclaimed only)
--   bank_token_claim(device_hash, investment_id, active) -> { payout, balance }
-- Errors: account_not_found, bank_inactive, tokens_locked, bad_term,
--         bad_amount, over_cap, too_many, insufficient_tokens, not_found,
--         not_matured, already_claimed
-- ============================================================================

create table if not exists public.bank_token_investments (
    id          uuid        primary key default gen_random_uuid(),
    account_id  uuid        not null references public.accounts(id) on delete cascade,
    principal   bigint      not null check (principal > 0),
    months      int         not null check (months in (1, 3, 6)),
    rate_pct    numeric     not null,     -- monthly %, locked at start
    total_pct   numeric     not null,     -- whole-term %, locked at start
    payout      bigint      not null,     -- principal + interest
    started_at  timestamptz not null default now(),
    matures_at  timestamptz not null,
    claimed     boolean     not null default false,
    claimed_at  timestamptz
);
alter table public.bank_token_investments enable row level security;  -- no client policies
create index if not exists bank_token_investments_open
    on public.bank_token_investments (account_id) where not claimed;


-- Monthly rate % for a (luck, bank level). Mirrors BusinessDistrict.bank_monthly_rate.
create or replace function public._bank_monthly_rate(p_luck int, p_level int)
returns numeric
language sql
immutable
as $$
    select 0.02
         + round((greatest(1, least(coalesce(p_luck, 1), 20)) - 1)::numeric / 19 * 20) / 10
         + case when coalesce(p_level, 0) >= 15 then 1.0
                when coalesce(p_level, 0) >= 10 then 0.5
                else 0.0 end;
$$;
revoke all on function public._bank_monthly_rate(int, int) from anon, authenticated;

create or replace function public._bank_term_bonus(p_months int)
returns numeric
language sql
immutable
as $$
    select case p_months when 1 then 1.0 when 3 then 1.1 when 6 then 1.25 else null end;
$$;
revoke all on function public._bank_term_bonus(int) from anon, authenticated;

create or replace function public._bank_token_cap(p_level int)
returns bigint
language sql
immutable
as $$
    select case when p_level >= 15 then 1000000000
                when p_level >= 10 then 100000000
                when p_level >= 5  then 100000
                else 0 end::bigint;
$$;
revoke all on function public._bank_token_cap(int) from anon, authenticated;

create or replace function public._bank_max_investments(p_level int)
returns int
language sql
immutable
as $$
    select case when p_level >= 15 then 12
                when p_level >= 10 then 5
                when p_level >= 5  then 3
                when p_level >= 1  then 1
                else 0 end;
$$;
revoke all on function public._bank_max_investments(int) from anon, authenticated;


create or replace function public._bank_inv_json(r public.bank_token_investments)
returns json
language sql
stable
as $$
    select json_build_object(
        'id', r.id, 'principal', r.principal, 'months', r.months,
        'rate_pct', r.rate_pct, 'total_pct', r.total_pct, 'payout', r.payout,
        'started_at', extract(epoch from r.started_at),
        'matures_at', extract(epoch from r.matures_at),
        'matured', now() >= r.matures_at);
$$;
revoke all on function public._bank_inv_json(public.bank_token_investments) from anon, authenticated;


-- ── Invest ──────────────────────────────────────────────────────────────────
create or replace function public.bank_token_invest(
    p_device_hash text,
    p_amount      bigint,
    p_months      int,
    p_bank_level  int,
    p_luck        int,
    p_active      boolean
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_level   int  := greatest(0, least(coalesce(p_bank_level, 0), 15));
    v_bonus   numeric := public._bank_term_bonus(p_months);
    v_rate    numeric;
    v_total   numeric;
    v_open    int;
    v_balance bigint;
    v_row     public.bank_token_investments%rowtype;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if not coalesce(p_active, false) then return json_build_object('error', 'bank_inactive'); end if;
    if v_level < 5 then return json_build_object('error', 'tokens_locked'); end if;
    if v_bonus is null then return json_build_object('error', 'bad_term'); end if;
    if p_amount is null or p_amount <= 0 then return json_build_object('error', 'bad_amount'); end if;
    if p_amount > public._bank_token_cap(v_level) then return json_build_object('error', 'over_cap'); end if;

    -- Lock the account row: serializes balance + open-count checks.
    select token_balance into v_balance from public.accounts where id = v_account for update;

    select count(*) into v_open from public.bank_token_investments
    where account_id = v_account and not claimed;
    if v_open >= public._bank_max_investments(v_level) then
        return json_build_object('error', 'too_many');
    end if;
    if v_balance < p_amount then return json_build_object('error', 'insufficient_tokens'); end if;

    v_rate  := public._bank_monthly_rate(p_luck, v_level);
    v_total := v_rate * p_months * v_bonus;

    update public.accounts set token_balance = token_balance - p_amount
    where id = v_account
    returning token_balance into v_balance;

    insert into public.bank_token_investments
        (account_id, principal, months, rate_pct, total_pct, payout, matures_at)
    values
        (v_account, p_amount, p_months, v_rate, v_total,
         p_amount + floor(p_amount * v_total / 100)::bigint,
         now() + make_interval(days => 30 * p_months))
    returning * into v_row;

    return json_build_object('investment', public._bank_inv_json(v_row), 'balance', v_balance);
end;
$$;
grant execute on function public.bank_token_invest(text, bigint, int, int, int, boolean) to anon, authenticated;


-- ── List (unclaimed) ────────────────────────────────────────────────────────
create or replace function public.bank_token_list(p_device_hash text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    return json_build_object('investments', coalesce((
        select json_agg(public._bank_inv_json(r) order by r.matures_at)
        from public.bank_token_investments r
        where r.account_id = v_account and not r.claimed
    ), '[]'::json));
end;
$$;
grant execute on function public.bank_token_list(text) to anon, authenticated;


-- ── Claim a matured investment ──────────────────────────────────────────────
create or replace function public.bank_token_claim(
    p_device_hash   text,
    p_investment_id uuid,
    p_active        boolean
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_row     public.bank_token_investments%rowtype;
    v_balance bigint;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if not coalesce(p_active, false) then return json_build_object('error', 'bank_inactive'); end if;

    select * into v_row from public.bank_token_investments
    where id = p_investment_id and account_id = v_account
    for update;
    if v_row.id is null then return json_build_object('error', 'not_found'); end if;
    if v_row.claimed then return json_build_object('error', 'already_claimed'); end if;
    if now() < v_row.matures_at then return json_build_object('error', 'not_matured'); end if;

    update public.bank_token_investments set claimed = true, claimed_at = now()
    where id = v_row.id;
    update public.accounts set token_balance = token_balance + v_row.payout
    where id = v_account
    returning token_balance into v_balance;

    return json_build_object('payout', v_row.payout, 'balance', v_balance);
end;
$$;
grant execute on function public.bank_token_claim(text, uuid, boolean) to anon, authenticated;
