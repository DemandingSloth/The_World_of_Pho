-- Server-backed unique/giveaway promo codes.
-- Devs can create single-use or limited-use codes directly in Supabase without
-- shipping a new client build or exposing codes in the app binary.

CREATE TABLE IF NOT EXISTS public.promo_codes (
    code           text PRIMARY KEY,
    reward_type    text NOT NULL,
    reward_payload jsonb NOT NULL DEFAULT '{}'::jsonb,
    label          text NOT NULL DEFAULT '',
    max_uses       int NOT NULL DEFAULT 1,
    uses_count     int NOT NULL DEFAULT 0,
    active         boolean NOT NULL DEFAULT true,
    expires_at     timestamptz,
    note           text NOT NULL DEFAULT '',
    created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.promo_redemptions (
    id          bigserial PRIMARY KEY,
    code        text NOT NULL REFERENCES public.promo_codes(code) ON DELETE CASCADE,
    redeemer_id text NOT NULL,
    username    text,
    redeemed_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (code, redeemer_id)
);

ALTER TABLE public.promo_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promo_redemptions ENABLE ROW LEVEL SECURITY;

-- No direct table access; all client redemptions go through redeem_promo_code().

CREATE OR REPLACE FUNCTION public.redeem_promo_code(
    p_code        text,
    p_redeemer_id text,
    p_username    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_code        text := upper(trim(coalesce(p_code, '')));
    v_redeemer_id text := NULLIF(trim(coalesce(p_redeemer_id, '')), '');
    v_username    text := NULLIF(trim(coalesce(p_username, '')), '');
    v_promo       public.promo_codes%ROWTYPE;
BEGIN
    IF v_code = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Invalid code.');
    END IF;

    IF v_redeemer_id IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Unable to identify player for code redemption.');
    END IF;

    -- Lock the promo row so concurrent claims on a 1-use code cannot race.
    SELECT * INTO v_promo
    FROM public.promo_codes
    WHERE code = v_code
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Invalid code.');
    END IF;

    IF NOT v_promo.active THEN
        RETURN jsonb_build_object('ok', false, 'error', 'This code is no longer active.');
    END IF;

    IF v_promo.expires_at IS NOT NULL AND v_promo.expires_at <= now() THEN
        RETURN jsonb_build_object('ok', false, 'error', 'This code has expired.');
    END IF;

    IF v_promo.max_uses > 0 AND v_promo.uses_count >= v_promo.max_uses THEN
        RETURN jsonb_build_object('ok', false, 'error', 'This code has already been claimed.');
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.promo_redemptions
        WHERE code = v_code AND redeemer_id = v_redeemer_id
    ) THEN
        RETURN jsonb_build_object('ok', false, 'error', 'You already redeemed this code.');
    END IF;

    INSERT INTO public.promo_redemptions (code, redeemer_id, username)
    VALUES (v_code, v_redeemer_id, v_username);

    UPDATE public.promo_codes
    SET uses_count = uses_count + 1
    WHERE code = v_code;

    RETURN jsonb_build_object(
        'ok', true,
        'code', v_promo.code,
        'reward_type', v_promo.reward_type,
        'reward_payload', v_promo.reward_payload,
        'label', v_promo.label
    );
END;
$$;

-- Drop the older 7-arg signature if 125_promo_codes.sql was already run earlier.
DROP FUNCTION IF EXISTS public.create_promo_codes(text, jsonb, text, int, int, text, timestamptz);

-- Admin/SQL-editor helper to generate a batch of unique promo codes
-- (uses a SLOTH-XXXX-XXXX prefix so they never collide visually with PHO-XXXX-XXXX backup codes).
-- Example:
--   SELECT * FROM public.create_promo_codes('shovels', '{"qty": 1000000000}'::jsonb, '1B Shovels', 5, 1, 'Discord giveaway');
CREATE OR REPLACE FUNCTION public.create_promo_codes(
    p_reward_type    text,
    p_reward_payload jsonb DEFAULT '{}'::jsonb,
    p_label          text DEFAULT '',
    p_count          int DEFAULT 1,
    p_max_uses       int DEFAULT 1,
    p_note           text DEFAULT '',
    p_expires_at     timestamptz DEFAULT NULL,
    p_prefix         text DEFAULT 'SLOTH'
)
RETURNS TABLE(generated_code text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_prefix   text := upper(trim(coalesce(NULLIF(p_prefix, ''), 'SLOTH')));
    v_n        int := 0;
    v_part1    text;
    v_part2    text;
    v_code     text;
    v_i        int;
BEGIN
    WHILE v_n < greatest(1, p_count) LOOP
        v_part1 := '';
        v_part2 := '';
        FOR v_i IN 1..4 LOOP
            v_part1 := v_part1 || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
            v_part2 := v_part2 || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
        END LOOP;
        v_code := v_prefix || '-' || v_part1 || '-' || v_part2;

        BEGIN
            INSERT INTO public.promo_codes (code, reward_type, reward_payload, label, max_uses, expires_at, note)
            VALUES (v_code, p_reward_type, coalesce(p_reward_payload, '{}'::jsonb), coalesce(p_label, ''), p_max_uses, p_expires_at, coalesce(p_note, ''));
            generated_code := v_code;
            RETURN NEXT;
            v_n := v_n + 1;
        EXCEPTION WHEN unique_violation THEN
            -- Retry on collision.
        END;
    END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.redeem_promo_code(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.redeem_promo_code(text, text, text) TO anon, authenticated;

-- Code generation is admin/SQL-editor/service_role only.
REVOKE ALL ON FUNCTION public.create_promo_codes(text, jsonb, text, int, int, text, timestamptz, text) FROM PUBLIC, anon, authenticated;
