-- ============================================================================
-- Migration 120: Player Profiles ("The Crowd")
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace).
--
-- Each player's game publishes a SNAPSHOT of their profile. Sections the player
-- has switched off are never sent (the client sends null / leaves them out of
-- `data`), so hidden info never reaches the server.
--
-- Columns kept as real columns so the crowd list can sort/search them:
--   level, lifetime_xp, net_worth   (null = hidden by the player)
--   show_tokens                     (if true, get_profile adds the LIVE token
--                                    balance from accounts.token_balance)
--   data jsonb                      (stable horses, display gallery, high
--                                    scores, achievements … whatever sections
--                                    are visible; capped at 64 KB)
--   updated_at                      ("recently active")
--
-- The username always comes from accounts (never trusted from the client).
--
-- RPCs:
--   publish_profile(device_hash, level, lifetime_xp, net_worth, show_tokens, data)
--        -> { ok: true }
--   list_profiles(search, sort, limit, offset)
--        sort: 'name' | 'net_worth' | 'level' | 'recent' (default 'recent')
--        -> { profiles: [{ account_id, username, level, net_worth, last_active }] }
--   get_profile(account_id)
--        -> { profile: { account_id, username, level, lifetime_xp, net_worth,
--                        tokens, data, last_active } }
-- Errors: account_not_found, data_too_large, not_found
-- ============================================================================

create table if not exists public.profiles (
    account_id   uuid        primary key references public.accounts(id) on delete cascade,
    level        int,
    lifetime_xp  bigint,
    net_worth    bigint,
    show_tokens  boolean     not null default true,
    data         jsonb       not null default '{}'::jsonb,
    updated_at   timestamptz not null default now()
);
alter table public.profiles enable row level security;  -- no client policies
create index if not exists profiles_updated_at on public.profiles (updated_at desc);
create index if not exists profiles_net_worth  on public.profiles (net_worth desc nulls last);
create index if not exists profiles_level      on public.profiles (level desc nulls last);


-- ── publish_profile ─────────────────────────────────────────────────────────
create or replace function public.publish_profile(
    p_device_hash text,
    p_level       int,
    p_lifetime_xp bigint,
    p_net_worth   bigint,
    p_show_tokens boolean,
    p_data        jsonb
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_acct uuid;
    v_data jsonb := coalesce(p_data, '{}'::jsonb);
begin
    select id into v_acct from public.accounts where device_hash = p_device_hash;
    if v_acct is null then
        return json_build_object('error', 'account_not_found');
    end if;
    if jsonb_typeof(v_data) <> 'object' then
        v_data := '{}'::jsonb;
    end if;
    if pg_column_size(v_data) > 65536 then
        return json_build_object('error', 'data_too_large');
    end if;

    insert into public.profiles (account_id, level, lifetime_xp, net_worth, show_tokens, data, updated_at)
    values (
        v_acct,
        case when p_level is null then null else greatest(0, p_level) end,
        case when p_lifetime_xp is null then null else greatest(0, p_lifetime_xp) end,
        case when p_net_worth is null then null else greatest(0, p_net_worth) end,
        coalesce(p_show_tokens, false),
        v_data,
        now()
    )
    on conflict (account_id) do update set
        level       = excluded.level,
        lifetime_xp = excluded.lifetime_xp,
        net_worth   = excluded.net_worth,
        show_tokens = excluded.show_tokens,
        data        = excluded.data,
        updated_at  = now();

    return json_build_object('ok', true);
end;
$$;


-- ── list_profiles ───────────────────────────────────────────────────────────
create or replace function public.list_profiles(
    p_search text default '',
    p_sort   text default 'recent',
    p_limit  int  default 50,
    p_offset int  default 0
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_search text := '%' || replace(replace(coalesce(trim(p_search), ''), '%', ''), '_', '\_') || '%';
    v_limit  int  := greatest(1, least(coalesce(p_limit, 50), 100));
    v_offset int  := greatest(0, coalesce(p_offset, 0));
    v_rows   json;
begin
    select coalesce(json_agg(r), '[]'::json) into v_rows from (
        select p.account_id, a.username, p.level, p.net_worth, p.updated_at as last_active
        from public.profiles p
        join public.accounts a on a.id = p.account_id
        where a.username ilike v_search
        order by
            case when p_sort = 'name'      then lower(a.username) end asc,
            case when p_sort = 'net_worth' then p.net_worth end desc nulls last,
            case when p_sort = 'level'     then p.level end desc nulls last,
            p.updated_at desc
        limit v_limit offset v_offset
    ) r;
    return json_build_object('profiles', v_rows);
end;
$$;


-- ── get_profile ─────────────────────────────────────────────────────────────
create or replace function public.get_profile(p_account_id uuid)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_p public.profiles%rowtype;
    v_a public.accounts%rowtype;
begin
    select * into v_p from public.profiles where account_id = p_account_id;
    if not found then
        return json_build_object('error', 'not_found');
    end if;
    select * into v_a from public.accounts where id = p_account_id;
    return json_build_object('profile', json_build_object(
        'account_id',  v_p.account_id,
        'username',    v_a.username,
        'level',       v_p.level,
        'lifetime_xp', v_p.lifetime_xp,
        'net_worth',   v_p.net_worth,
        'tokens',      case when v_p.show_tokens then v_a.token_balance else null end,
        'data',        v_p.data,
        'last_active', v_p.updated_at
    ));
end;
$$;


grant execute on function public.publish_profile(text, int, bigint, bigint, boolean, jsonb) to anon, authenticated;
grant execute on function public.list_profiles(text, text, int, int)                      to anon, authenticated;
grant execute on function public.get_profile(uuid)                                         to anon, authenticated;
