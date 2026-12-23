# Treasures

Four finds in each of the six layers, 24 in all: a clay oil lamp, mosaic pieces, shell beads and so on. Each has a one-line fact about how people lived. They are described as kinds of objects, not as real museum pieces.

- A find comes after 2 to 9 minutes of digging, about every 5 minutes. The chance is per second of digging, not per swing, so fast tools and Auto Dig get no more finds than bare hands.
- Pieces the player still misses are five times as likely as ones they have.
- A repeat pays the value of 15 units of that layer's material. A full layer pays 150 units, all six pay 150,000 coins and the title Archaeologist. All of it grows with `(rebirths + 1) ^ 1.65`.

Simulated with the module itself: a layer takes 29 to 31 minutes on average (9 in 10 players within 46), the whole museum 3.0 hours of digging (9 in 10 within 3.6). Repeats add about 3% to what bare hands earn, and 7.5% at most between 0 and 10 rebirths.

## Saved field: `treasures`

`found[pieceId] = count`, `claimed[setId]`, `wait` (seconds of digging since the last find) and `last` (time of the last swing). Never rename a piece or layer id.

## Wiring

The hub covers it. Facts used: `swings` and `depth`, both from the dig handler. `depth` decides the layer. The roll happens on the server with `math.random`.

- Action: `{ kind = "claimTreasureSet", set = "Topsoil" }`, or `"All"`. Sets: `Topsoil`, `Clay`, `Stone`, `DeepRock`, `MagmaCore`, `Israel`.
- Snapshot `systems.treasures`: `found`, `claimed`, `ready`, `count`, `total`. Names and facts are in `Treasures.Layers`, which the client can require.
- Feedback: `treasure` for each find, with its name, fact and coins, for a small reveal; `treasureSet` (`set`, `coins`, `title`).

## Assumptions to check

- One accepted swing gives one call with `swings = 1`.
- The facts are common knowledge written short for children. Have someone read them over before launch.
- There are no icons. The ids are ready to be matched with asset ids later.
