# Collection book

Every pet, layer material and vein a player has ever had, even after selling, merging or trading it away. Pets also remember their best rarity. A full page pays once:

| Page | Entries | Coins at rebirth 0 |
|---|---|---|
| Pet Egg | 6 pets | 2,500 |
| Deep Egg | 12 pets | 12,500 |
| Core Egg | 6 pets | 60,000 |
| Materials | 6 | 20,000 |
| Veins | 6 | 30,000 |

Coins grow with `(rebirths + 1) ^ 1.65`. Claiming every page gives the title Curator.

**Check the egg pages before launch.** Only the Pet Egg list is in the notes. How the other 18 pets split over the Deep Egg and the Core Egg is a guess. Compare `Collection.PAGES` with the game's egg tables: a pet no egg contains would make its page impossible.

## Saved field: `collection`

Three short strings with one character per id, plus `pages`. Positions come from the `PETS`, `MATERIALS` and `VEINS` lists, so **only ever add ids at the end of those lists**. Pages can be edited freely; a page someone finished stays finished.

## Wiring

The hub covers it. Facts used: `items`, `resources`, `vein`. Send `items` for every way to get a pet: eggs, merges, crates, drops, quest and daily rewards. Trades are reported by the hub itself. Anything missed is picked up on the next join if the player still has it.

- Action: `{ kind = "claimCollectionPage", page = "PetEgg" }`.
- Snapshot `systems.collection`: `ready` for the badge, and `pages` with `found`, `total`, `coins`, `ready`, `claimed` and `entries`. It is the largest part of the snapshot. To save traffic, send only the saved field and `rebirths`, and call `Collection.view` on the client.
- Feedback: `collectionPage` (`page`, `coins`).

The service file is called `CollectionIndexService` because Roblox already has a `CollectionService`.
