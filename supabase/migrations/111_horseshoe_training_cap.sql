-- ============================================================================
-- Migration 111: Horseshoes also raise the training cap of their stat
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Requires 082 (horseshoe equip + _horse_horseshoe_bonus_pct), 101 (shared
-- training limit) and 107 (horse prestige + set_horse_prestige).
--
-- Horseshoes already boost a horse's race Speed (copper) / Endurance (iron) by
-- 1%..25% depending on how many the owner has. Now the same bonus also raises
-- the MOST that one training session of that stat can earn:
--   copper shoe + Sprint training (speed)     -> session cap × (1 + bonus)
--   iron shoe   + Hurdle training (endurance) -> session cap × (1 + bonus)
-- Grooming is unaffected.
--
-- The bonus level is count-based (how many shoes the owner holds), which lives
-- in the player's save, so the client reports it via set_horse_prestige (same
-- as the prestige levels). Stored per account so it also applies when a
-- guildmate trains the horse in the paddock (it's the OWNER's shoes).
-- ============================================================================


-- ── Storage ─────────────────────────────────────────────────────────────────
alter table public.accounts
    add column if not exists horseshoe_copper_level int not null default 0,
    add column if not exists horseshoe_iron_level   int not null default 0;


-- ── set_horse_prestige (supersedes 107): + horseshoe levels ─────────────────
-- New args default to NULL = "leave unchanged", so older clients that only send
-- the two prestige levels keep working. Old signature dropped to avoid an
-- ambiguous overload.
drop function if exists public.set_horse_prestige(text, int, int);

create or replace function public.set_horse_prestige(
    p_device_hash    text,
    p_training_level int,
    p_stable_level   int,
    p_copper_level   int default null,
    p_iron_level     int default null
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_account uuid;
    v_train   int := least(greatest(coalesce(p_training_level, 0), 0), 10);
    v_stable  int := least(greatest(coalesce(p_stable_level, 0), 0), 10);
begin
    select id into v_account from public.accounts where device_hash = p_device_hash;
    if v_account is null then
        return json_build_object('error', 'account_not_found');
    end if;

    update public.accounts
    set prestige_training_level = v_train,
        prestige_stable_level   = v_stable,
        horseshoe_copper_level  = coalesce(least(greatest(p_copper_level, 0), 10), horseshoe_copper_level),
        horseshoe_iron_level    = coalesce(least(greatest(p_iron_level,   0), 10), horseshoe_iron_level)
    where id = v_account;

    return json_build_object('ok', true,
        'training_level', v_train,
        'stable_level',   v_stable,
        'training_cap',   public._horse_training_session_cap(v_account),
        'capacity',       public._horse_stable_capacity(v_account));
end;
$$;
grant execute on function public.set_horse_prestige(text, int, int, int, int) to anon, authenticated;


-- ── Per-horse, per-kind session cap ─────────────────────────────────────────
-- The owner's normal session cap, raised by the horse's equipped shoe when the
-- training kind matches the shoe's stat.
create or replace function public._horse_training_cap_for(p_horse_id uuid, p_kind text)
returns numeric
language plpgsql
stable
security definer
set search_path = public
as $$
declare
    v_owner uuid;
    v_shoe  text;
    v_cap   numeric;
    v_level int := 0;
begin
    select owner_id, horseshoe into v_owner, v_shoe from public.horses where id = p_horse_id;
    v_cap := public._horse_training_session_cap(v_owner);
    if v_shoe = 'copper' and p_kind = 'sprint' then
        select horseshoe_copper_level into v_level from public.accounts where id = v_owner;
    elsif v_shoe = 'iron' and p_kind = 'hurdle' then
        select horseshoe_iron_level into v_level from public.accounts where id = v_owner;
    end if;
    if coalesce(v_level, 0) > 0 then
        v_cap := round(v_cap * (1.0 + public._horse_horseshoe_bonus_pct(v_level)), 2);
    end if;
    return v_cap;
end;
$$;
revoke all on function public._horse_training_cap_for(uuid, text) from anon, authenticated;


-- ── train_horse (supersedes 101): cap now includes the horseshoe ────────────
create or replace function public.train_horse(
    p_device_hash text,
    p_horse_id    uuid,
    p_kind        text,
    p_score       int,
    p_train_mult  numeric default 1.0
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_account   uuid;
    v_horse     public.horses%rowtype;
    v_limit     int := public._horse_training_daily_limit();
    v_used      int;
    v_cap       numeric;
    v_gain      numeric;
    v_mult      numeric;
    v_stat      text;
    v_ceiling   numeric;
    v_current   numeric;
    v_new       numeric;
    v_life_cost int := 0;
    v_new_life  numeric;
    v_new_cap   numeric;
    v_retired   boolean := false;
begin
    v_account := public._horse_resolve_account(p_device_hash);
    if v_account is null then
        return json_build_object('error', 'account_not_found');
    end if;

    if p_kind not in ('sprint', 'hurdle', 'groom') then
        return json_build_object('error', 'invalid_kind');
    end if;

    select * into v_horse from public.horses where id = p_horse_id for update;
    if not found then
        return json_build_object('error', 'horse_not_found');
    end if;
    if v_horse.owner_id <> v_account then
        return json_build_object('error', 'not_your_horse');
    end if;
    if v_horse.status <> 'active' then
        return json_build_object('error', 'horse_retired');
    end if;

    v_used := public._horse_sessions_today(p_horse_id, p_kind);
    if v_used >= v_limit then
        return json_build_object('error', 'already_trained',
            'sessions_today', v_used, 'limit', v_limit, 'remaining', 0,
            'resets_at', public._horse_training_resets_at());
    end if;

    v_cap  := public._horse_training_cap_for(p_horse_id, p_kind);
    v_gain := public._horse_training_gain(p_score, v_cap);
    v_mult := least(greatest(coalesce(p_train_mult, 1.0), 1.0), 5.0);
    v_gain := round(v_gain * v_mult, 2);

    if p_kind = 'groom' then
        v_stat    := 'life_cap';
        v_ceiling := 500;
        if v_horse.life_cap >= v_ceiling then
            return json_build_object('error', 'at_ceiling', 'stat', v_stat, 'ceiling', v_ceiling);
        end if;
        v_gain     := greatest(0.50, round(v_gain / 2.0, 2));
        v_new_life := least(v_ceiling, round(v_horse.life + v_gain, 2));
        v_new_cap  := greatest(v_horse.life_cap, v_new_life);
        v_gain     := round(v_new_life - v_horse.life, 2);
        update public.horses set life = v_new_life, life_cap = v_new_cap where id = p_horse_id;
    else
        if p_kind = 'sprint' then
            v_stat := 'speed';      v_ceiling := 500; v_current := v_horse.speed;
        else
            v_stat := 'endurance';  v_ceiling := 500; v_current := v_horse.endurance;
        end if;
        if v_current >= v_ceiling then
            return json_build_object('error', 'at_ceiling', 'stat', v_stat, 'ceiling', v_ceiling);
        end if;
        v_new  := least(v_ceiling, round(v_current + v_gain, 2));
        v_gain := round(v_new - v_current, 2);
        if p_kind = 'sprint' then
            update public.horses set speed = v_new where id = p_horse_id;
        else
            update public.horses set endurance = v_new where id = p_horse_id;
        end if;

        v_life_cost := public._horse_training_life_cost(p_score);
        v_new_life  := round(v_horse.life - v_life_cost, 2);
        if v_new_life <= 0 then
            v_new_life := 0;
            v_retired  := true;
            update public.horses set life = 0, status = 'retired' where id = p_horse_id;
            delete from public.guild_paddock where horse_id = p_horse_id;
        else
            update public.horses set life = v_new_life where id = p_horse_id;
        end if;
    end if;

    v_used := public._horse_record_session(p_horse_id, p_kind);

    perform public.record_horse_guild_activity(p_device_hash, 'train_sessions', 1);

    select * into v_horse from public.horses where id = p_horse_id;

    return json_build_object(
        'ok', true,
        'kind', p_kind, 'stat', v_stat, 'gain', v_gain, 'cap', v_cap,
        'life_cost', v_life_cost, 'retired', v_retired,
        'remaining', greatest(0, v_limit - v_used),
        'resets_at', public._horse_training_resets_at(),
        'horse', json_build_object(
            'id', v_horse.id, 'name', v_horse.name, 'breed', v_horse.breed,
            'life', v_horse.life, 'life_cap', v_horse.life_cap,
            'speed', v_horse.speed, 'endurance', v_horse.endurance,
            'status', v_horse.status, 'wins', v_horse.wins, 'races_run', v_horse.races_run
        )
    );
end;
$$;
grant execute on function public.train_horse(text, uuid, text, int, numeric) to anon, authenticated;


-- ── train_paddock_horse (supersedes 101): cap uses the OWNER's shoes ────────
create or replace function public.train_paddock_horse(
    p_device_hash text,
    p_horse_id    uuid,
    p_kind        text,
    p_score       int
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_trainer   uuid;
    v_guild     uuid;
    v_pad       public.guild_paddock%rowtype;
    v_horse     public.horses%rowtype;
    v_today     date := (now() at time zone 'utc')::date;
    v_limit     int := public._horse_training_daily_limit();
    v_used      int;
    v_cap       numeric;
    v_gain      numeric;
    v_stat      text;
    v_ceiling   numeric;
    v_current   numeric;
    v_new       numeric;
    v_life_cost int := 0;
    v_new_life  numeric;
    v_new_cap   numeric;
    v_retired   boolean := false;
begin
    v_trainer := public._horse_resolve_account(p_device_hash);
    if v_trainer is null then
        return json_build_object('error', 'account_not_found');
    end if;
    if p_kind not in ('sprint', 'hurdle', 'groom') then
        return json_build_object('error', 'invalid_kind');
    end if;

    v_guild := public._horse_guild_of(v_trainer);
    if v_guild is null then
        return json_build_object('error', 'not_horse_guild');
    end if;

    select * into v_pad from public.guild_paddock where horse_id = p_horse_id;
    if not found then
        return json_build_object('error', 'not_paddocked');
    end if;
    if v_pad.guild_id <> v_guild then
        return json_build_object('error', 'not_same_guild');
    end if;

    select * into v_horse from public.horses where id = p_horse_id for update;
    if not found then
        return json_build_object('error', 'horse_not_found');
    end if;
    if v_horse.status <> 'active' then
        return json_build_object('error', 'horse_retired');
    end if;

    v_used := public._horse_sessions_today(p_horse_id, p_kind);
    if v_used >= v_limit then
        return json_build_object('error', 'already_trained',
            'sessions_today', v_used, 'limit', v_limit, 'remaining', 0,
            'resets_at', public._horse_training_resets_at());
    end if;

    -- Gain uses the OWNER's cap (their perks + their horseshoes).
    v_cap  := public._horse_training_cap_for(p_horse_id, p_kind);
    v_gain := public._horse_training_gain(p_score, v_cap);

    if p_kind = 'groom' then
        v_stat    := 'life_cap';
        v_ceiling := 500;
        if v_horse.life_cap >= v_ceiling then
            return json_build_object('error', 'at_ceiling', 'stat', v_stat, 'ceiling', v_ceiling);
        end if;
        v_gain     := greatest(0.50, round(v_gain / 2.0, 2));
        v_new_life := least(v_ceiling, round(v_horse.life + v_gain, 2));
        v_new_cap  := greatest(v_horse.life_cap, v_new_life);
        v_gain     := round(v_new_life - v_horse.life, 2);
        update public.horses set life = v_new_life, life_cap = v_new_cap where id = p_horse_id;
    else
        if p_kind = 'sprint' then
            v_stat := 'speed';      v_ceiling := 500; v_current := v_horse.speed;
        else
            v_stat := 'endurance';  v_ceiling := 500; v_current := v_horse.endurance;
        end if;
        if v_current >= v_ceiling then
            return json_build_object('error', 'at_ceiling', 'stat', v_stat, 'ceiling', v_ceiling);
        end if;
        v_new  := least(v_ceiling, round(v_current + v_gain, 2));
        v_gain := round(v_new - v_current, 2);
        if p_kind = 'sprint' then
            update public.horses set speed = v_new where id = p_horse_id;
        else
            update public.horses set endurance = v_new where id = p_horse_id;
        end if;

        v_life_cost := public._horse_training_life_cost(p_score);
        v_new_life  := round(v_horse.life - v_life_cost, 2);
        if v_new_life <= 0 then
            v_new_life := 0;
            v_retired  := true;
            update public.horses set life = 0, status = 'retired' where id = p_horse_id;
            delete from public.guild_paddock where horse_id = p_horse_id;
        else
            update public.horses set life = v_new_life where id = p_horse_id;
        end if;
    end if;

    v_used := public._horse_record_session(p_horse_id, p_kind);

    insert into public.paddock_training (horse_id, trainer_id, kind, trained_day, sessions, updated_at)
    values (p_horse_id, v_trainer, p_kind, v_today, 1, now())
    on conflict (horse_id, trainer_id, kind) do update
        set trained_day = excluded.trained_day,
            sessions = public.paddock_training.sessions + 1,
            updated_at = now();

    perform public.record_horse_guild_activity(p_device_hash, 'train_sessions', 1);

    select * into v_horse from public.horses where id = p_horse_id;

    return json_build_object(
        'ok', true,
        'kind', p_kind, 'stat', v_stat, 'gain', v_gain, 'cap', v_cap,
        'life_cost', v_life_cost, 'retired', v_retired,
        'remaining', greatest(0, v_limit - v_used),
        'resets_at', public._horse_training_resets_at(),
        'horse', json_build_object(
            'id', v_horse.id, 'name', v_horse.name, 'breed', v_horse.breed,
            'life', v_horse.life, 'life_cap', v_horse.life_cap,
            'speed', v_horse.speed, 'endurance', v_horse.endurance,
            'status', v_horse.status, 'wins', v_horse.wins, 'races_run', v_horse.races_run
        )
    );
end;
$$;
grant execute on function public.train_paddock_horse(text, uuid, text, int) to anon, authenticated;
