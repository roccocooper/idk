# Achievements

Twelve lifetime goals that survive rebirth: materials, sales, depth, veins, rare gems, eggs, merges, crates, daily quests, weekly chests, rebirths and Israel stones. Each has 4 to 7 tiers. Reaching a tier shows a toast, and the player claims the coins from the screen. The last tier of eight goals also gives a title.

- A tier pays `coins * (rebirths + 1) ^ 1.65`, using the rebirth count **when the tier was reached**. Waiting to claim gains nothing.
- Depth, rebirths and Israel start from what an old profile already proves. Those tiers are marked as paid, so an update day does not flood the economy. Other goals start at 0, because the past was never counted.

## Saved field: `achievements`

`tracks[id] = { n, at }`: the running number, and for each reached tier the rebirth count, or a mark for paid. Never rename a track id or reorder tiers. New tiers go at the end.

## Wiring

The hub covers it. Facts used: `resources`, `sellCoins`, `depth`, `vein`, `hatched`, `merged`, `crates`, `quests`, `chests`, plus `rebirths`, `bestDepth` and `sawIsrael` in the draft. A fact the game does not send leaves that goal at 0, so hide or remove goals without a source.

- Action: `{ kind = "claimAchievement", track = "depth", tier = 1 }`.
- Snapshot `systems.achievements`: `ready` for the badge, and `tracks[id] = { n, tiers }`, where `tiers[i]` is the coins waiting and 0 means claimed. Goals without progress are left out. Names, texts and goals are in `Achievements.TRACKS`, which the client can require.
- Feedback: `achievementReached` (`reached`), `achievementClaimed` (`track`, `tier`, `coins`, `title`).

## Assumptions to check

- `resources` counts what was really added to the bag, not what a full bag refused.
- The deepest goal is 1,550 studs, because the last voxel may not report exactly 1,600.
