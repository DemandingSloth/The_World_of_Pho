-- Cloud Save Backups: stores compressed SaveBackup payloads keyed by a short,
-- unique, human-friendly code (e.g. PHO-8K2M-9X4P).

CREATE TABLE IF NOT EXISTS public.save_backups (
    code       text PRIMARY KEY,
    account_id text,
    username   text,
    payload    text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS save_backups_account_id_uidx
    ON public.save_backups (account_id)
    WHERE account_id IS NOT NULL;

ALTER TABLE public.save_backups ENABLE ROW LEVEL SECURITY;

-- No direct table access; all reads/writes go through SECURITY DEFINER RPCs.

CREATE OR REPLACE FUNCTION public.upload_save_backup(
    p_payload    text,
    p_account_id text DEFAULT NULL,
    p_username   text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_code     texta;
    v_part1    text;
    v_part2    text;
    v_i        int;
    v_attempts int := 0;
    v_account_id text := NULLIF(trim(coalesce(p_account_id, '')), '');
    v_username   text := NULLIF(trim(coalesce(p_username, '')), '');
BEGIN
    IF p_payload IS NULL OR length(trim(p_payload)) = 0 THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Backup payload is empty.');
    END IF;

    IF v_account_id IS NOT NULL THEN
        UPDATE public.save_backups
        SET payload    = p_payload,
            username   = coalesce(v_username, username),
            updated_at = now()
        WHERE account_id = v_account_id
        RETURNING code INTO v_code;

        IF v_code IS NOT NULL THEN
            RETURN jsonb_build_object('ok', true, 'code', v_code);
        END IF;
    END IF;

    LOOP
        v_attempts := v_attempts + 1;
        IF v_attempts > 20 THEN
            RETURN jsonb_build_object('ok', false, 'error', 'Could not generate a unique backup code. Please try again.');
        END IF;

        v_part1 := '';
        v_part2 := '';
        FOR v_i IN 1..4 LOOP
            v_part1 := v_part1 || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
            v_part2 := v_part2 || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
        END LOOP;
        v_code := 'PHO-' || v_part1 || '-' || v_part2;

        BEGIN
            INSERT INTO public.save_backups (code, account_id, username, payload)
            VALUES (v_code, NULLIF(trim(coalesce(p_account_id, '')), ''), NULLIF(trim(coalesce(p_username, '')), ''), p_payload);
            EXIT;
        EXCEPTION WHEN unique_violation THEN
            -- Retry with a new random code.
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'code', v_code);
END;
$$;

CREATE OR REPLACE FUNCTION public.download_save_backup(p_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_clean   text;
    v_payload text;
BEGIN
    v_clean := upper(regexp_replace(coalesce(p_code, ''), '\s+', '', 'g'));
    IF v_clean = '' THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Enter a backup code first.');
    END IF;

    SELECT payload INTO v_payload
    FROM public.save_backups
    WHERE code = v_clean;

    IF v_payload IS NULL THEN
        RETURN jsonb_build_object('ok', false, 'error', 'Backup code not found.');
    END IF;

    RETURN jsonb_build_object('ok', true, 'payload', v_payload);
END;
$$;

REVOKE ALL ON FUNCTION public.upload_save_backup(text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.download_save_backup(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.upload_save_backup(text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.download_save_backup(text) TO anon, authenticated;
