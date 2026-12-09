# Discord badges: notes for the verify bot

The game shows Discord badges on The Crowd profile and applies their bonuses.
Badges are stored on the server and only the bot can grant or remove them.
Linking a Discord user to a game account is not built yet. Once the bot knows
a player's game `account_id` (the `accounts.id` uuid), it uses the functions
below.

## Setup

Run `supabase/migrations/124_discord_badges.sql` in the Supabase SQL editor.

## Calling the functions

Use the **service role key**. The bot functions refuse the anon key. Call them
like any Supabase RPC, for example:

```
POST {SUPABASE_URL}/rest/v1/rpc/set_account_badges
apikey: {SERVICE_ROLE_KEY}
Authorization: Bearer {SERVICE_ROLE_KEY}
Content-Type: application/json

{ "p_account_id": "<uuid>", "p_badge_ids": ["pho", "moonturtle"] }
```

| Function | Body | Result |
|---|---|---|
| `set_account_badges` | `p_account_id`, `p_badge_ids` (text array) | Replaces the player's whole badge set. `{ ok: true, badges: [...] }` |
| `grant_badge` | `p_account_id`, `p_badge_id` | Adds one badge (no error if they already have it). `{ ok: true }` |
| `revoke_badge` | `p_account_id`, `p_badge_id` | Removes one badge. `{ ok: true }` |

Errors come back as `{ error: "account_not_found" }` or `{ error: "invalid_badge_id" }`.
Badge ids must be lowercase letters, digits or `_`, up to 32 characters.

`set_account_badges` is the simplest to use: after checking which servers a
player is in, send the full list. Sending an empty list removes all badges.

## Badge ids

| Id | Discord server |
|---|---|
| `pho` | The Pho Discord |
| `moonturtle` | The Moon Turtle Discord |

Re-sync when a member joins or leaves either server, so a player who leaves
loses the badge.

## Adding a new badge

1. Add an entry to `BADGES` in `scripts/profiles/discord_badges.gd` (name,
   server, icon path, bonus text) and wire up its bonus.
2. Have the bot grant the new id.

Older game versions ignore ids they don't know, so the bot can start granting
a new id before every player has updated.

## How the game reads badges

- `get_my_badges(p_device_hash)`: the player's own badges. The game caches them
  so the bonuses work offline, and refreshes every 10 minutes and when the
  player opens their profile.
- `get_profile(p_account_id)`: now includes `badges`, or `null` when the player
  has hidden their Discord Badges section.
