-- ============================================================================
-- Migration 124: Discord profile badges ("The Crowd")
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace).
--
-- Badges are granted by the Discord verify bot, never by the game client, so
-- players can't award themselves one. The client only READS badges.
--
-- Badge ids are plain text ('pho', 'moonturtle', ...). The game keeps the list
-- of known badges (name, icon, bonus) in scripts/profiles/discord_badges.gd;
-- adding a badge = one entry there + the bot granting the new id. Unknown ids
-- are stored but ignored by older game versions.
--
-- Table:
--   account_badges (account_id, badge_id, granted_at)
--
-- Client RPCs (anon/authenticated):
--   get_my_badges(device_hash)       -> { badges: ['pho', ...] }
--   get_profile(account_id)          -> same as migration 120, plus
--                                       'badges': [...] when the player shows
--                                       the Discord Badges section, else null
--
-- Bot RPCs (service_role ONLY — call with the service key):
--   grant_badge(account_id, badge_id)        -> { ok: true }
--   revoke_badge(account_id, badge_id)       -> { ok: true }
--   set_account_badges(account_id, badge_ids text[])
--        replaces the account's whole badge set -> { ok: true, badges: [...] }
--
-- Linking a Discord user to a game account is NOT part of this migration; the
-- bot resolves the account_id however that flow ends up working.
--
-- Errors: account_not_found, invalid_badge_id
-- ============================================================================

create table if not exists public.account_badges (
    account_id  uuid        not null references public.accounts(id) on delete cascade,
    badge_id    text        not null check (badge_id ~ '^[a-z0-9_]{1,32}$'),
    granted_at  timestamptz not null default now(),
    primary key (account_id, badge_id)
);
alter table public.account_badges enable row level security;  -- no client policies


-- ── get_my_badges (client) ──────────────────────────────────────────────────
create or replace function public.get_my_badges(p_device_hash text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_acct uuid;
begin
    select id into v_acct from public.accounts where device_hash = p_device_hash;
    if v_acct is null then
        return json_build_object('error', 'account_not_found');
    end if;
    return json_build_object('badges', coalesce(
        (select json_agg(badge_id order by granted_at) from public.account_badges where account_id = v_acct),
        '[]'::json));
end;
$$;


-- ── get_profile (replaces migration 120's version; adds 'badges') ──────────
-- 'badges' is included only when the player's Discord Badges section is shown
-- (profile data key 'badges_visible'; missing = shown).
create or replace function public.get_profile(p_account_id uuid)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_p public.profiles%rowtype;
    v_a public.accounts%rowtype;
    v_badges json := null;
begin
    select * into v_p from public.profiles where account_id = p_account_id;
    if not found then
        return json_build_object('error', 'not_found');
    end if;
    select * into v_a from public.accounts where id = p_account_id;
    if coalesce((v_p.data->>'badges_visible')::boolean, true) then
        v_badges := coalesce(
            (select json_agg(badge_id order by granted_at) from public.account_badges where account_id = p_account_id),
            '[]'::json);
    end if;
    return json_build_object('profile', json_build_object(
        'account_id',  v_p.account_id,
        'username',    v_a.username,
        'level',       v_p.level,
        'lifetime_xp', v_p.lifetime_xp,
        'net_worth',   v_p.net_worth,
        'tokens',      case when v_p.show_tokens then v_a.token_balance else null end,
        'data',        v_p.data,
        'badges',      v_badges,
        'last_active', v_p.updated_at
    ));
end;
$$;


-- ── Bot RPCs (service_role only) ────────────────────────────────────────────
create or replace function public.grant_badge(p_account_id uuid, p_badge_id text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
    if not exists (select 1 from public.accounts where id = p_account_id) then
        return json_build_object('error', 'account_not_found');
    end if;
    if p_badge_id is null or p_badge_id !~ '^[a-z0-9_]{1,32}$' then
        return json_build_object('error', 'invalid_badge_id');
    end if;
    insert into public.account_badges (account_id, badge_id)
    values (p_account_id, p_badge_id)
    on conflict (account_id, badge_id) do nothing;
    return json_build_object('ok', true);
end;
$$;

create or replace function public.revoke_badge(p_account_id uuid, p_badge_id text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
    delete from public.account_badges where account_id = p_account_id and badge_id = p_badge_id;
    return json_build_object('ok', true);
end;
$$;

create or replace function public.set_account_badges(p_account_id uuid, p_badge_ids text[])
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_ids text[] := coalesce(p_badge_ids, array[]::text[]);
    v_id  text;
begin
    if not exists (select 1 from public.accounts where id = p_account_id) then
        return json_build_object('error', 'account_not_found');
    end if;
    foreach v_id in array v_ids loop
        if v_id is null or v_id !~ '^[a-z0-9_]{1,32}$' then
            return json_build_object('error', 'invalid_badge_id');
        end if;
    end loop;
    delete from public.account_badges
     where account_id = p_account_id and not (badge_id = any (v_ids));
    insert into public.account_badges (account_id, badge_id)
    select p_account_id, unnest(v_ids)
    on conflict (account_id, badge_id) do nothing;
    return json_build_object('ok', true, 'badges', to_json(v_ids));
end;
$$;


grant execute on function public.get_my_badges(text) to anon, authenticated;
grant execute on function public.get_profile(uuid)   to anon, authenticated;

revoke execute on function public.grant_badge(uuid, text)          from public, anon, authenticated;
revoke execute on function public.revoke_badge(uuid, text)         from public, anon, authenticated;
revoke execute on function public.set_account_badges(uuid, text[]) from public, anon, authenticated;
grant  execute on function public.grant_badge(uuid, text)          to service_role;
grant  execute on function public.revoke_badge(uuid, text)         to service_role;
grant  execute on function public.set_account_badges(uuid, text[]) to service_role;
