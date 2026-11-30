-- ============================================================================
-- Migration 117: Lucky prize machines stay playable after the shop is swapped out
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Requires migrations 114 + 116. Safe to re-run (create or replace).
--
-- Machines are permanently unlocked once earned (Lucky L1 / L5 / L10), so a
-- player can still spend their Play Tokens after maxing Lucky's Lucky Loot and
-- moving it out of a district slot. This redefines lucky_play WITHOUT the
-- 'shop_inactive' check (rate <= 0). Tokens are still only EARNED at the
-- reported rate, which the client sends as 0 while the shop isn't active
-- (and _lucky_accrue clamps to 0..15 per migration 116). Otherwise identical
-- to migration 114's lucky_play.
-- ============================================================================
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
