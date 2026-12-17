-- Shared `public.game_admins` allowlist and Cheat Code Admin Panel RPCs.
-- Follows the same device_hash -> account_id pattern as lucky_admins (migration 115).
--
-- Granting full admin access:
--   INSERT INTO public.game_admins (account_id, note)
--   SELECT id, 'Lead dev' FROM public.accounts WHERE username = 'YourUsername'
--   ON CONFLICT (account_id) DO NOTHING;
--
-- Granting scoped access (e.g. promo codes only):
--   INSERT INTO public.game_admins (account_id, scopes, note)
--   VALUES ('<account-uuid>', ARRAY['promo'], 'Community manager')
--   ON CONFLICT (account_id) DO UPDATE SET scopes = EXCLUDED.scopes;

CREATE TABLE IF NOT EXISTS public.game_admins (
    account_id uuid PRIMARY KEY REFERENCES public.accounts(id) ON DELETE CASCADE,
    scopes     text[] NOT NULL DEFAULT ARRAY['all']::text[],
    note       text NOT NULL DEFAULT '',
    added_at   timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.game_admins ENABLE ROW LEVEL SECURITY;
-- No direct client policies; all checks go through SECURITY DEFINER functions.

-- General admin check usable by any backend RPC.
CREATE OR REPLACE FUNCTION public.is_game_admin(
    p_device_hash text,
    p_scope       text DEFAULT 'all'
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_account uuid;
    v_scope   text := lower(trim(coalesce(NULLIF(p_scope, ''), 'all')));
BEGIN
    IF p_device_hash IS NULL OR trim(p_device_hash) = '' THEN
        RETURN false;
    END IF;
    v_account := public._guild_resolve_account(p_device_hash);
    IF v_account IS NULL THEN
        RETURN false;
    END IF;
    RETURN EXISTS (
        SELECT 1
        FROM public.game_admins
        WHERE account_id = v_account
          AND ('all' = ANY(scopes) OR v_scope = ANY(scopes))
    );
END;
$$;

-- Client-callable RPC for any admin panel UI check.
CREATE OR REPLACE FUNCTION public.check_game_admin(
    p_device_hash text,
    p_scope       text DEFAULT 'all'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    RETURN jsonb_build_object(
        'ok', true,
        'is_admin', public.is_game_admin(p_device_hash, p_scope)
    );
END;
$$;

-- Scoped promo admin check.
CREATE OR REPLACE FUNCTION public._is_promo_admin(p_device_hash text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    RETURN public.is_game_admin(p_device_hash, 'promo');
END;
$$;

CREATE OR REPLACE FUNCTION public.promo_is_admin(p_device_hash text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    RETURN jsonb_build_object('ok', true, 'is_admin', public._is_promo_admin(p_device_hash));
END;
$$;

CREATE OR REPLACE FUNCTION public.promo_admin_list(
    p_device_hash text,
    p_limit       int DEFAULT 100
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_codes jsonb;
BEGIN
    IF NOT public._is_promo_admin(p_device_hash) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Unauthorized.');
    END IF;

    SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_codes
    FROM (
        SELECT code, reward_type, reward_payload, label, max_uses, uses_count, active, expires_at, note, created_at
        FROM public.promo_codes
        ORDER BY created_at DESC
        LIMIT greatest(1, least(coalesce(p_limit, 100), 250))
    ) t;

    RETURN jsonb_build_object('ok', true, 'codes', v_codes);
END;
$$;

CREATE OR REPLACE FUNCTION public.promo_admin_upsert(
    p_device_hash    text,
    p_code           text,
    p_reward_type    text,
    p_reward_payload jsonb DEFAULT '{}'::jsonb,
    p_label          text DEFAULT '',
    p_max_uses       int DEFAULT 1,
    p_note           text DEFAULT '',
    p_expires_at     timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_code        text := upper(trim(coalesce(p_code, '')));
    v_reward_type text := lower(trim(coalesce(p_reward_type, '')));
BEGIN
    IF NOT public._is_promo_admin(p_device_hash) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Unauthorized.');
    END IF;

    IF v_code = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Code cannot be empty.');
    END IF;

    IF v_reward_type = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Reward type is required.');
    END IF;

    INSERT INTO public.promo_codes (code, reward_type, reward_payload, label, max_uses, active, expires_at, note)
    VALUES (
        v_code,
        v_reward_type,
        coalesce(p_reward_payload, '{}'::jsonb),
        coalesce(p_label, ''),
        coalesce(p_max_uses, 1),
        true,
        p_expires_at,
        coalesce(p_note, '')
    )
    ON CONFLICT (code) DO UPDATE SET
        reward_type    = EXCLUDED.reward_type,
        reward_payload = EXCLUDED.reward_payload,
        label          = EXCLUDED.label,
        max_uses       = EXCLUDED.max_uses,
        expires_at     = EXCLUDED.expires_at,
        note           = EXCLUDED.note;

    RETURN jsonb_build_object('ok', true, 'code', v_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.promo_admin_set_active(
    p_device_hash text,
    p_code        text,
    p_active      boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_code text := upper(trim(coalesce(p_code, '')));
BEGIN
    IF NOT public._is_promo_admin(p_device_hash) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Unauthorized.');
    END IF;

    UPDATE public.promo_codes
    SET active = coalesce(p_active, false)
    WHERE code = v_code;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Code not found.');
    END IF;

    RETURN jsonb_build_object('ok', true, 'code', v_code, 'active', coalesce(p_active, false));
END;
$$;

CREATE OR REPLACE FUNCTION public.promo_admin_delete(
    p_device_hash text,
    p_code        text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_code text := upper(trim(coalesce(p_code, '')));
BEGIN
    IF NOT public._is_promo_admin(p_device_hash) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Unauthorized.');
    END IF;

    DELETE FROM public.promo_codes
    WHERE code = v_code;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Code not found.');
    END IF;

    RETURN jsonb_build_object('ok', true, 'code', v_code);
END;
$$;

REVOKE ALL ON FUNCTION public.is_game_admin(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._is_promo_admin(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.check_game_admin(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promo_is_admin(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promo_admin_list(text, int) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promo_admin_upsert(text, text, text, jsonb, text, int, text, timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promo_admin_set_active(text, text, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promo_admin_delete(text, text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.check_game_admin(text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promo_is_admin(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promo_admin_list(text, int) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promo_admin_upsert(text, text, text, jsonb, text, int, text, timestamptz) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promo_admin_set_active(text, text, boolean) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promo_admin_delete(text, text) TO anon, authenticated;
