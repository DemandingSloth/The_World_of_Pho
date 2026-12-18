-- ============================================================================
-- Migration 125: Discord Account Linking
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run (create if not exists / create or replace).
--
-- Tables:
--   discord_links (discord_user_id, account_id, linked_at, notifications_enabled)
--   discord_link_codes (code, account_id, expires_at, used_at)
--
-- Client RPC (anon, authenticated):
--   create_discord_link_code(p_device_hash text)
--        -> { ok, code, expires_in_seconds }
--
-- Bot RPCs (service_role ONLY — call with the service key):
--   bot_redeem_link_code(p_code text, p_discord_user_id text)
--        -> { ok, account_id, username, error }
--   bot_unlink_discord(p_discord_user_id text)
--        -> { ok, account_id, error }
--   bot_get_linked_account(p_discord_user_id text)
--        -> { linked, account_id, username, token_balance, notifications_enabled, linked_at }
-- ============================================================================

create table if not exists public.discord_links (
    discord_user_id       text        primary key,
    account_id            uuid        unique not null references public.accounts(id) on delete cascade,
    linked_at             timestamptz not null default now(),
    notifications_enabled boolean     not null default true
);
alter table public.discord_links enable row level security;  -- no client policies

create table if not exists public.discord_link_codes (
    code        text        primary key check (code ~ '^[0-9A-F]{8}$'),
    account_id  uuid        not null references public.accounts(id) on delete cascade,
    expires_at  timestamptz not null,
    used_at     timestamptz
);
alter table public.discord_link_codes enable row level security;  -- no client policies
create index if not exists discord_link_codes_account_id on public.discord_link_codes (account_id);


-- ── create_discord_link_code (client) ───────────────────────────────────────
create or replace function public.create_discord_link_code(p_device_hash text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_acct uuid;
    v_code text;
begin
    select id into v_acct from public.accounts where device_hash = p_device_hash;
    if v_acct is null then
        return json_build_object('ok', false, 'error', 'account_not_found');
    end if;

    delete from public.discord_link_codes
     where account_id = v_acct and used_at is null;

    v_code := upper(encode(gen_random_bytes(4), 'hex'));

    insert into public.discord_link_codes (code, account_id, expires_at)
    values (v_code, v_acct, now() + interval '10 minutes');

    return json_build_object(
        'ok', true,
        'code', v_code,
        'expires_in_seconds', 600
    );
end;
$$;


-- ── Bot RPCs (service_role only) ────────────────────────────────────────────
create or replace function public.bot_redeem_link_code(
    p_code            text,
    p_discord_user_id text
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_clean_code text := upper(trim(coalesce(p_code, '')));
    v_row        public.discord_link_codes%rowtype;
    v_username   text;
begin
    if p_discord_user_id is null or length(trim(p_discord_user_id)) = 0 then
        return json_build_object('ok', false, 'account_id', null, 'username', null, 'error', 'invalid_discord_user_id');
    end if;

    if v_clean_code !~ '^[0-9A-F]{8}$' then
        return json_build_object('ok', false, 'account_id', null, 'username', null, 'error', 'invalid_code');
    end if;

    select * into v_row from public.discord_link_codes where code = v_clean_code;
    if not found then
        return json_build_object('ok', false, 'account_id', null, 'username', null, 'error', 'code_not_found');
    end if;

    if v_row.used_at is not null then
        return json_build_object('ok', false, 'account_id', null, 'username', null, 'error', 'code_already_used');
    end if;

    if v_row.expires_at <= now() then
        return json_build_object('ok', false, 'account_id', null, 'username', null, 'error', 'code_expired');
    end if;

    update public.discord_link_codes
       set used_at = now()
     where code = v_clean_code;

    -- Ensure this game account isn't still bound to a different Discord user.
    delete from public.discord_links
     where account_id = v_row.account_id
       and discord_user_id <> p_discord_user_id;

    insert into public.discord_links (discord_user_id, account_id, linked_at, notifications_enabled)
    values (p_discord_user_id, v_row.account_id, now(), true)
    on conflict (discord_user_id) do update set
        account_id = excluded.account_id,
        linked_at  = now();

    select username into v_username from public.accounts where id = v_row.account_id;

    return json_build_object(
        'ok', true,
        'account_id', v_row.account_id,
        'username', v_username,
        'error', null
    );
end;
$$;

create or replace function public.bot_unlink_discord(p_discord_user_id text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_acct uuid;
begin
    delete from public.discord_links
     where discord_user_id = p_discord_user_id
    returning account_id into v_acct;

    if v_acct is null then
        return json_build_object('ok', false, 'account_id', null, 'error', 'not_linked');
    end if;

    return json_build_object('ok', true, 'account_id', v_acct, 'error', null);
end;
$$;

create or replace function public.bot_get_linked_account(p_discord_user_id text)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_link public.discord_links%rowtype;
    v_acct public.accounts%rowtype;
begin
    select * into v_link from public.discord_links where discord_user_id = p_discord_user_id;
    if not found then
        return json_build_object(
            'linked', false,
            'account_id', null,
            'username', null,
            'token_balance', null,
            'notifications_enabled', null,
            'linked_at', null
        );
    end if;

    select * into v_acct from public.accounts where id = v_link.account_id;

    return json_build_object(
        'linked', true,
        'account_id', v_acct.id,
        'username', v_acct.username,
        'token_balance', v_acct.token_balance,
        'notifications_enabled', v_link.notifications_enabled,
        'linked_at', v_link.linked_at
    );
end;
$$;


grant execute on function public.create_discord_link_code(text) to anon, authenticated;

revoke execute on function public.bot_redeem_link_code(text, text) from public, anon, authenticated;
revoke execute on function public.bot_unlink_discord(text)       from public, anon, authenticated;
revoke execute on function public.bot_get_linked_account(text)   from public, anon, authenticated;
grant  execute on function public.bot_redeem_link_code(text, text) to service_role;
grant  execute on function public.bot_unlink_discord(text)       to service_role;
grant  execute on function public.bot_get_linked_account(text)   to service_role;
