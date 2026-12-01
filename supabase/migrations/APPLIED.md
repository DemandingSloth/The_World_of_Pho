# Applied migrations

Record of which migrations have been run in the Supabase SQL editor.
Update this file whenever a new migration is run.

| Migration | Status | Notes |
|---|---|---|
| 001–103 | ✅ Run | 103 (guild sales) run with the revised price floor: score × 1,000 / 5,000 / 10,000 by total upgrade levels (≤5 / 6–10 / 11+). |
| 104 | ✅ Run | Trader's Tongue: server-side mission boost window + claim_mission doubling. |
| 105 | ✅ Run | Restore account to this device with a recovery code (restore_account_to_device). |
| 106 | ✅ Run | Sell guild to the game (Guild Exchange): paid at floor, re-listed at floor + 5%, max 3 held. |
| 107 | ✅ Run | Horse prestige: Master Trainer (training cap 11→50) + Bigger Barn (+1→+10 stable slots). |
| 108 | ✅ Run | Horse market: listed horses can't be paddocked; buyers don't see unbuyable listings. |
| 109 | ✅ Run | My Bets: get_my_bets returns placed_at, race_name, resolved_at. |
| 110 | ✅ Run | get_server_time — anchor for the TrustedClock anti clock-change system. |
| 111 | ✅ Run | Horseshoes raise the training cap of their stat (copper→Sprint, iron→Hurdle), like Master Trainer. |
| 112 | ✅ Run | rename_horse — owners can rename their horses (free, 1–24 chars). |
| 113 | ✅ Run | Fix batch_plant_guild_garden (grid_rows/grid_cols) — Community Garden Auto-Plant works again. |
| 114 | ✅ Run | Lucky's Lucky Loot prize machines (wheel / claw / gumball), Play Tokens, prize pools, admin (Slothy, by account id). |
| 115 | ✅ Run | Lucky unlock bonuses (+5 Play Tokens per tier, once each) + admin-only token grant (SlothsPlayTokens). |
| 116 | ✅ Run | Lucky Play Token rate capped at 15/day server-side (1/day at L1 … 15/day at L15). |
| 117 | ✅ Run | lucky_play without the shop_inactive check — earned machines stay playable after Lucky is swapped out. |
| 118 | ✅ Run | Bank of Pho token investments (Business Extras): invest / list / claim, rates + caps enforced server-side. |
| 119 | ✅ Run | Guild sale score = levels × (unspent + invested points); floor multipliers ×20 / ×100 / ×200. |

Next new migration number: **120**.
