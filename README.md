# Roblox Data Persistence System

A production-grade player-data system for Roblox built on `DataStoreService`, with
**session locking**, **retry + exponential backoff**, **auto-save**, **safe
shutdown saves**, **schema reconciliation**, and **versioned migrations**. It
saves player stats (coins, level, XP, inventory, playtime) reliably across
servers and sessions — including the dangerous fast-rejoin / teleport edge case
that corrupts naïve implementations.

---

## What it does

When a player joins, the server atomically **locks** their data record so no
other server can write to it at the same time, loads it, and back-fills any new
fields from the default template. While they play, their data auto-saves on an
interval (refreshing the lock). When they leave — or the server shuts down — the
data is saved one last time and the lock is released. If the DataStore is
unreachable or another live server still holds the lock, the player is safely
**kicked with a friendly message** instead of risking an overwrite of their real
save.

## Features

- **Session locking via `UpdateAsync`** — atomic read-modify-write prevents two
  servers from saving the same player simultaneously (the #1 cause of data loss
  on rejoins/teleports).
- **Stale-lock recovery** — if a server crashes without releasing a lock, the
  lock auto-expires and the next server can safely reclaim it.
- **Retry with exponential backoff** — transient DataStore failures are retried
  (1s → 2s → 4s …) instead of silently losing data.
- **Auto-save loop** — every player is saved on a configurable interval; failures
  are logged, not swallowed.
- **Safe shutdown** — `BindToClose` saves and releases every active player in
  parallel before the server dies.
- **Schema reconciliation** — add a field to the default template and every
  existing player gets it automatically on next load.
- **Versioned migrations** — a clean hook for breaking schema changes.
- **Generic core + game-specific layer** — `DataManager` is reusable across
  projects; `StatsAPI` holds your game's rules (coin/XP/inventory logic).
- **Live HUD** — a code-built client HUD that stays in sync via a server→client
  RemoteEvent (display only; server stays authoritative).
- **Demo chat commands** — try it instantly without building a game.

## Project structure

Files are named with Rojo conventions (`.server.lua` = `Script`,
`.client.lua` = `LocalScript`, `.lua` = `ModuleScript`) and laid out by the
Roblox service they belong in:

```
ReplicatedStorage/
  DataConfig.lua              ModuleScript — shared config, default template, XP curve
ServerScriptService/
  DataManager.lua            ModuleScript — core: locking, retries, load/save/release
  Replication.lua            ModuleScript — owns the server→client RemoteEvent
  StatsAPI.lua               ModuleScript — game logic (AddCoins / AddXP / inventory)
  PlayerDataHandler.server.lua  Script    — join/leave/auto-save/BindToClose wiring
  DemoCommands.server.lua    Script       — optional chat commands for demoing
StarterGui/
  StatsDisplay.client.lua    LocalScript  — code-built HUD, syncs from the server
default.project.json         Rojo project file (optional)
```

## Setup

### Step 1 — Enable DataStore API access (required)

In Roblox Studio: **Game Settings → Security → "Enable Studio Access to API
Services"** → ON. DataStores only work in a **published** place, so publish the
place first (**File → Publish to Roblox**). DataStores do **not** work in local
"Play Solo" without this enabled.

### Step 2 — Add the code

**Option A — Manually (no extra tools):**

1. In `ReplicatedStorage`, insert a `ModuleScript` named `DataConfig` and paste
   in `ReplicatedStorage/DataConfig.lua`.
2. In `ServerScriptService`, insert:
   - `ModuleScript` **DataManager** ← `DataManager.lua`
   - `ModuleScript` **Replication** ← `Replication.lua`
   - `ModuleScript` **StatsAPI** ← `StatsAPI.lua`
   - `Script` **PlayerDataHandler** ← `PlayerDataHandler.server.lua`
   - `Script` **DemoCommands** ← `DemoCommands.server.lua` (optional)
3. In `StarterGui`, insert a `LocalScript` named `StatsDisplay` ←
   `StatsDisplay.client.lua`.

> The RemoteEvent is created automatically by the `Replication` module — you
> don't need to add it by hand.

**Option B — With [Rojo](https://rojo.space):** drop this folder in your repo and
run `rojo serve`, then connect from the Rojo Studio plugin. The included
`default.project.json` maps every file to the right service.

### Step 3 — Test it

1. Press **Play**.
2. The HUD appears top-left showing Level / Coins / XP / Items.
3. In chat (you must be the place owner, or just be in Studio), try:
   - `:coins 500`
   - `:xp 80` (watch it level up)
   - `:give Sword`
   - `:data` (prints your full data table to the Output window)
4. Stop and re-play — your values persist.

### Step 4 — Use it in your own game

From any server script:

```lua
local StatsAPI = require(game.ServerScriptService.StatsAPI)

StatsAPI.AddCoins(player, 100)
if StatsAPI.TrySpendCoins(player, 50) then
    -- purchase succeeded
end
local levelsGained = StatsAPI.AddXP(player, 80)
StatsAPI.AddItem(player, "Sword")
```

Add new saved fields by editing `DataConfig.DefaultData` (and the `ProfileData`
type). Existing players get the new fields automatically.

## Configuration

All tunables live in `ReplicatedStorage/DataConfig.lua`:

| Setting | Default | Meaning |
|---|---|---|
| `DataStoreName` | `PlayerData_v1` | The store key namespace (permanent once live) |
| `AutoSaveInterval` | `90` | Seconds between auto-saves |
| `Lock.ExpireSeconds` | `300` | When an abandoned lock becomes reclaimable |
| `Lock.AcquireAttempts` | `8` | Retries while another live server holds the lock |
| `Retry.MaxAttempts` | `5` | Retries per DataStore call before giving up |
| `DataVersion` | `1` | Bump + add a migration for breaking schema changes |

## Production notes

- Remove `DemoCommands` before shipping — it's a showcase helper, not real admin.
- DataStores have per-key write limits; the auto-save interval + session lock keep
  writes well within budget for normal player counts.
- The system fails **safe**: when in doubt it refuses to overwrite real data and
  asks the player to rejoin, rather than risking corruption.

---

## Case study (portfolio blurb)

> **Reliable cross-server player data for Roblox.** I built a production-grade
> persistence layer on `DataStoreService` that eliminates the data-loss and
> duplication bugs that plague naïve `GetAsync/SetAsync` implementations. It uses
> atomic `UpdateAsync` session locking to guarantee a single writer per player
> across servers (correctly handling fast rejoins and teleports), exponential-
> backoff retries for transient API failures, interval auto-saving, and
> parallel save-on-shutdown via `BindToClose`. A schema-reconciliation and
> versioned-migration system lets the data model evolve without breaking existing
> saves, and the architecture cleanly separates a reusable generic core from
> game-specific logic. The result is a drop-in foundation that protects player
> progression — the thing players care about most.
