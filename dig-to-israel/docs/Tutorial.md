# Tutorial

A new player gets one objective at a time, with a pointer and the Shopkeeper as guide:

1. **FillBag**: dig until the bag is full. Selling early also counts.
2. **Sell**: sell the loot.
3. **BuyTool**: buy the Wood Shovel (200 coins). Any first tool counts.

Finishing pays 60 coins, once ever. Players can skip at any time and pick the guide up again from Settings. After it is finished, the same button replays the tips, which pay nothing.

Steps are proven by the server's facts, never by the client. A player who already dug past 100 studs, has rebirthed, or owns a better tool or bag never sees the guide.

## Saved field: `tutorial`

`state` (active, done, skipped, exempt), `started`, `dig`, `sell`, `buy`, `paid`, `replay` (0 or the current tip).

## Wiring

The hub covers it. Facts used: `sellCoins`, `sellItems`, `boughtTool`, `boughtPack`, plus the bag, coins, tool and backpack in the draft. That is why `record` comes last in the update.

Optional extra in the hub's table, for Roblox's onboarding funnel:

```lua
funnel = function(player, step, name)
	AnalyticsService:LogOnboardingFunnelStepEvent(player, step, name)
end,
```

- Actions: `{ kind = "skipTutorial" }`, `{ kind = "replayTutorial" }`.
- Snapshot `systems.tutorial`: `mode` (guide, tips, off), `step`, `steps`, `text`, `say`, `pointer`, `progress = { have, goal, unit }`, `bagsLeft`.
- Feedback: `tutorialStep` (`step`), `tutorialDone` (`coins`).

`pointer` is a name for the client to map to a place or a button. The client must draw it.

## Assumptions to check

- The starter tool and bag are `Hands` and `Pockets`. Ids are compared without case, spaces, `_` or `-`.
- Bag sizes are copied into `SLOTS`. If `Config` changes, change them here too.
