-- ============================================================================
-- Migration 112: rename_horse — owners can rename their horses
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Requires 065 (horses).
--
-- Horses could only be named when bought; gifted horses (presents, cup prizes,
-- grants) got a game-picked name that could never be changed. Owners can now
-- rename any horse they own (active or retired), free.
--
-- Same name rule as buy_horse: trimmed, 1..24 characters. The client runs the
-- profanity filter (as it does when buying).
-- Returns { ok, horse_id, name } | { error }
--   errors: account_not_found, horse_not_found, not_your_horse, invalid_name
-- ============================================================================

create or replace function public.rename_horse(
    p_device_hash text,
    p_horse_id    uuid,
    p_name        text
)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
    v_account uuid;
    v_owner   uuid;
    v_name    text := btrim(coalesce(p_name, ''));
begin
    v_account := public._horse_resolve_account(p_device_hash);
    if v_account is null then
        return json_build_object('error', 'account_not_found');
    end if;

    if length(v_name) < 1 or length(v_name) > 24 then
        return json_build_object('error', 'invalid_name');
    end if;

    select owner_id into v_owner from public.horses where id = p_horse_id for update;
    if v_owner is null then
        return json_build_object('error', 'horse_not_found');
    end if;
    if v_owner <> v_account then
        return json_build_object('error', 'not_your_horse');
    end if;

    update public.horses set name = v_name where id = p_horse_id;

    return json_build_object('ok', true, 'horse_id', p_horse_id, 'name', v_name);
end;
$$;
grant execute on function public.rename_horse(text, uuid, text) to anon, authenticated;
