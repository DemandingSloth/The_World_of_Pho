-- ============================================================================
-- Migration 119: Guild sale score counts SPENT upgrade points too
-- ============================================================================
-- Run in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Requires 103 (guild sales) and 032 (upgrade cost curve). Safe to re-run.
--
-- Problem: score = total upgrade levels × UNSPENT upgrade points, so spending
-- points on an upgrade could LOWER a guild's sale price (e.g. 12 lv × 340 pts =
-- 4,080 -> buy a level for 100 pts -> 13 × 240 = 3,120).
--
-- Fix: score = total upgrade levels × (unspent points + points invested in
-- upgrades). "Invested" is rebuilt from each upgrade's current level using the
-- upgrade cost curve (_guild_upgrade_cost): an upgrade at level L has cost
-- sum(_guild_upgrade_cost(0 .. L-1)). Buying an upgrade moves points from
-- "unspent" to "invested" (same total) and adds a level, so it can only RAISE
-- the score now.
--
-- Note: levels bought before migration 032 (cheaper old curve) are valued at
-- the CURRENT curve — this is a valuation, not a refund.
--
-- Floor multipliers are scaled down ~50× to keep prices in their old range:
-- ×20 (≤5 levels) / ×100 (6–10) / ×200 (11+), was ×1,000 / ×5,000 / ×10,000.
-- The minimum score (50) is unchanged. The returned `points` is now held +
-- invested, so the client's "Upgrades × Points = Score" line stays correct.
-- Same signature as 103, so get_guild_sale_quote / list_guild_for_sale /
-- sell_guild_to_game pick this up automatically.
-- ============================================================================

-- Total points invested in all of a guild's upgrades at their current levels.
create or replace function public._guild_invested_points(p_guild_id uuid)
returns bigint
language sql
stable
security definer
set search_path = public
as $$
    select coalesce(sum(
        (select coalesce(sum(public._guild_upgrade_cost(l)), 0)
         from generate_series(0, greatest(gul.level, 0) - 1) as l)
    ), 0)::bigint
    from public.guild_upgrade_levels gul
    where gul.guild_id = p_guild_id;
$$;
revoke all on function public._guild_invested_points(uuid) from anon, authenticated;


create or replace function public._guild_sale_quote(p_guild_id uuid)
returns table (levels bigint, points bigint, score bigint, floor_price bigint)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
    v_levels bigint;
    v_points bigint;
    v_score  numeric;
    v_mult   numeric;
begin
    select coalesce(sum(level), 0) into v_levels
    from public.guild_upgrade_levels where guild_id = p_guild_id;
    select coalesce(upgrade_points, 0) + public._guild_invested_points(p_guild_id) into v_points
    from public.guilds where id = p_guild_id;
    v_points := coalesce(v_points, 0);
    v_score := v_levels::numeric * v_points::numeric;
    -- Multipliers scaled down ~50× (was 1,000 / 5,000 / 10,000) because the
    -- score now includes invested points, which are far larger than a typical
    -- unspent balance. Keeps prices near their old range while making upgrades
    -- raise the price instead of lowering it.
    v_mult  := case when v_levels <= 5  then 20
                    when v_levels <= 10 then 100
                    else 200 end;
    levels      := v_levels;
    points      := v_points;
    score       := least(v_score, 9000000000000000000)::bigint;
    floor_price := least(v_score * v_mult, 9000000000000000000)::bigint;
    return next;
end;
$$;
revoke all on function public._guild_sale_quote(uuid) from anon, authenticated;
