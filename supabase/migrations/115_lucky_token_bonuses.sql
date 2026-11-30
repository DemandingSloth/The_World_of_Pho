-- ============================================================================
-- Migration 115: Lucky's Lucky Loot — unlock bonuses + admin token grant
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Requires migration 114. Safe to re-run.
--
-- 1. lucky_claim_unlock_bonus(device_hash, tier)
--    Grants 5 Play Tokens the first time an account unlocks each machine tier
--    (tier 1 = Lucky L1, tier 2 = L5, tier 3 = L10). Exactly once per account
--    per tier, so the most this can ever grant is 15 tokens per account.
--    -> { granted (bool), balance }
--
-- 2. lucky_admin_grant_tokens(device_hash, amount)
--    Admin-only (lucky_admins): adds `amount` (1..1000) Play Tokens to the
--    CALLER's own balance. Used by the SlothsPlayTokens cheat code for testing.
--    -> { balance }
-- ============================================================================

create table if not exists public.lucky_unlock_bonuses (
    account_id uuid        not null references public.accounts(id) on delete cascade,
    tier       int         not null check (tier between 1 and 3),
    granted_at timestamptz not null default now(),
    primary key (account_id, tier)
);
alter table public.lucky_unlock_bonuses enable row level security;   -- no client policies


create or replace function public.lucky_claim_unlock_bonus(p_device_hash text, p_tier int)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account  uuid := public._guild_resolve_account(p_device_hash);
    v_inserted int;
    v_balance  bigint;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if p_tier is null or p_tier < 1 or p_tier > 3 then
        return json_build_object('error', 'bad_tier');
    end if;

    insert into public.lucky_unlock_bonuses (account_id, tier)
    values (v_account, p_tier)
    on conflict (account_id, tier) do nothing;
    get diagnostics v_inserted = row_count;

    insert into public.lucky_tokens (account_id) values (v_account)
    on conflict (account_id) do nothing;

    if v_inserted > 0 then
        update public.lucky_tokens set balance = balance + 5
        where account_id = v_account
        returning balance into v_balance;
    else
        select balance into v_balance from public.lucky_tokens where account_id = v_account;
    end if;

    return json_build_object('granted', v_inserted > 0, 'balance', v_balance);
end;
$$;
grant execute on function public.lucky_claim_unlock_bonus(text, int) to anon, authenticated;


create or replace function public.lucky_admin_grant_tokens(p_device_hash text, p_amount int)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
    v_account uuid := public._guild_resolve_account(p_device_hash);
    v_balance bigint;
begin
    if v_account is null then return json_build_object('error', 'account_not_found'); end if;
    if not public._lucky_is_admin(v_account) then return json_build_object('error', 'not_admin'); end if;
    if p_amount is null or p_amount < 1 or p_amount > 1000 then
        return json_build_object('error', 'bad_qty');
    end if;

    insert into public.lucky_tokens (account_id) values (v_account)
    on conflict (account_id) do nothing;
    update public.lucky_tokens set balance = balance + p_amount
    where account_id = v_account
    returning balance into v_balance;

    return json_build_object('balance', v_balance);
end;
$$;
grant execute on function public.lucky_admin_grant_tokens(text, int) to anon, authenticated;
