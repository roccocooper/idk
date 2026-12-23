# Module contract

These modules are written against the notes in DigToIsrael-Brain, not the game source. Everything the game has to supply is listed here, and nothing else is assumed.

## Layout

- `src/shared/<Name>.lua`: pure rules and data. No Roblox globals, no `require`, no yielding. Time, random numbers and config values come in as arguments.
- `src/server/<Name>Service.lua`: thin server layer. `Service.new(deps)` returns an object. It never touches a DataStore, a remote or a Roblox service directly, so it runs in the plain `luau` CLI too.
- `tests/<Name>.spec.luau`: run with `luau`. Uses `tests/support/testkit.luau`.
- `src/server/Systems.lua`: joins all the services behind one set of hooks. See `README.md`.
- `docs/<Name>.md`: rules, saved data and wiring for that system.

## What the game supplies (`deps`)

| Field | Expected behaviour | Basis in the notes |
|---|---|---|
| `rules` | the matching `src/shared/<Name>` module | our own file |
| `update(player, mutator)` | wraps `DataService.update`. Calls `mutator(draft)` at most once, synchronously, without yielding, and pushes a new `State` snapshot. Calls nothing if there is no loaded profile. Its return value is never used | DataStore, Daily Reward notes |
| `read(player)` | the loaded profile, or nil. Read only | **assumed**: accessor name is not in the notes |
| `save(player)` | wraps `DataService.save`; true only after a cloud write | DataStore note |
| `toast(player, text)` | fires the `Toast` remote | Index note |
| `feedback(player, payload)` | fires the `Feedback` remote | Index note |
| `now()` | `os.time()` (UTC seconds, server clock) | Daily Reward note |

A service may list extra fields in its own doc. Extra fields are optional, and the service works without them.

## Shape of a shared module

- `FIELD`: the name of its saved profile field.
- `default()`, `sanitize(raw, profile?, now?)`: see rule 3.
- `record(draft, facts, now, random?)`: called inside an update the game already makes. It creates the saved field when it is missing. Returns nil when there is nothing to tell the player, otherwise a table that `announce` understands.
- `view(profile, now)`: the small, client-safe part that goes in the `State` snapshot.

## Shape of a service

- `join(player)` after the profile loads, `leave(player)` before it is released, `tick()` about every 30 seconds. Each is present only if the system needs it.
- `announce(player, result)`: toasts and feedback for a `record` result, called after the update commits.
- `handle(player, payload) -> boolean`: for the `Action` remote. True when `payload.kind` belongs to this system, whether or not the request was accepted.

| System | Saved field | Action kinds |
|---|---|---|
| Tutorial | `tutorial` | `skipTutorial`, `replayTutorial` |
| Achievements | `achievements` | `claimAchievement` (`track`, `tier`) |
| Titles | `titles` | `equipTitle` (`title`), `unequipTitle` |
| Collection | `collection` | `claimCollectionPage` (`page`) |
| Treasures | `treasures` | `claimTreasureSet` (`set`) |
| SeasonalEvents | `season` | `claimEventStep` (`step`) |
| Leaderboards | `ranks` | none |
| Trading | `trades` | `trade` (`op`, ...) |

## The facts table

The game builds one table per update and every `record` reads the same one. Every field is optional, a system ignores fields it does not know, and none of them come from the client.

| Field | Meaning | Game code that knows it |
|---|---|---|
| `swings` | accepted swings, normally 1 | DigService |
| `resources` | `{ [name] = count }` just mined (Dirt, Clay, Stone, DeepRock, Magma, Israel) | DigService |
| `depth` | deepest voxel this swing removed, in studs | DigService |
| `vein` | vein name just hit (Coal, Iron, Gold, Emerald, Diamond, Israel Crystal) | DigService |
| `sellCoins`, `sellItems`, `sellFill` | coins paid, units sold, how full the bag was (0..1) | ShopService.sellContents |
| `items` | `{ [itemKey] = count }` just gained from any source | GearService, trades |
| `hatched`, `merged`, `crates` | eggs hatched, merges made, crates opened | GearService |
| `boughtTool`, `boughtPack` | id just bought | ShopService |
| `rebirthed` | true when this update is a rebirth, after `rebirths` went up | ShopService.rebirth |
| `quests`, `chests` | daily quests and weekly chests just claimed | QuestService |

## Rules every module follows

1. The client is untrusted. Validate the type, range, NaN and integer-ness of every remote value.
2. Check, mark, then pay inside one `update`. A repeated claim pays nothing.
3. A saved field has `default()` and `sanitize(raw, ...)`. Sanitize accepts any garbage (nil, wrong types, NaN, infinity, unknown ids) and returns a valid value. Unknown ids are dropped, and known progress is never lost.
4. Coins are clamped to 0..1e12, items to 80 keys and 99 per key, as in Config. Item keys look like `pet:Dove:Common`.
5. Rewards are not multiplied by passes or boosts. Rebirth scaling is `(rebirths + 1) ^ 1.65`, rounded to 10, as the other reward systems do.
6. No Robux products, no paid randomness, no invented asset ids (use 0 or leave out).
7. No second DataStore writer.
8. Wording about Israel, Judaism and any real people stays warm and respectful.
