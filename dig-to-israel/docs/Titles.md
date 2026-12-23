# Titles

Twenty-six names to wear overhead. They change nothing in the game.

- **From progress:** New Digger (everyone), Clay Breaker (200 studs), Stone Breaker (440), Core Seeker (1,040), Journey Complete (reached Israel), and four for 1, 3, 6 and 10 rebirths.
- **From achievements:** eight, one for each finished goal that has one.
- **From the others:** Curator (whole collection), Archaeologist (whole museum), and one for each seasonal event.

Titles are never taken away. To stop handing one out, set `retired = true` in the catalogue; owners keep it.

## Saved field: `titles`

`owned[id] = true` and `equipped`. Never rename an id.

## Wiring

The hub covers unlocking, and hands titles out for the other systems. Without the Titles part they still pay coins, and the missed titles arrive on a later join.

To show the title, add this to the hub's table. It is called when the text changes, with nil for no title:

```lua
present = function(player, display)
	-- display = { text, rarity, color }
	Overhead.setTitleLine(player, display)
end,
```

The notes describe a VIP tag above the head. Use one billboard with two lines, so the two never cover each other. The billboard must also be filled again when a character respawns: call the same function with `Titles.display(profile)` on `CharacterAdded`.

- Actions: `{ kind = "equipTitle", title = "DeepDigger" }`, `{ kind = "unequipTitle" }`.
- Snapshot `systems.titles`: `equipped`, `owned`. `Titles.menu(view)` turns that into rows for the screen, with a "how to get it" line.
- Feedback: `titleUnlocked` (`titles`).

## Assumptions to check

- `Overhead.setTitleLine` does not exist yet. It stands for whatever draws the VIP tag now.
- Titles are fixed texts, so they need no text filter.
