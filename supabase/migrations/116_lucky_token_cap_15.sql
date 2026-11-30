-- ============================================================================
-- Migration 116: Lucky Play Tokens — cap the daily rate at 15 (was 50)
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Requires migration 114. Safe to re-run (create or replace).
--
-- New scale: 1 token/day at Lucky level 1 up to 15/day at level 15 (one more
-- per level). The client reports its rate from its local Lucky level; this
-- clamps whatever it reports to 0..15 so a modified client can't claim more.
-- Identical to 114's _lucky_accrue except the clamp (50 -> 15).
-- ============================================================================

create or replace function public._lucky_accrue(p_account uuid, p_rate_per_day int)
returns public.lucky_tokens
language plpgsql
security definer
set search_path = public
as $$
declare
    v_row     public.lucky_tokens%rowtype;
    v_now     double precision := extract(epoch from now());
    v_rate    int := greatest(0, least(coalesce(p_rate_per_day, 0), 15));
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
