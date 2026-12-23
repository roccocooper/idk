# Dig to Israel: eight add-on systems

Standalone Luau modules for systems the game's design notes plan or leave room for, but that the game did not have yet. They were written from the notes, **without seeing the game's source**, and have **only run in the `luau` command line with a fake game around them, never in Roblox Studio**. There is no UI in here: each system sends the client the data a screen needs.

| System | What players get | Guide |
|---|---|---|
| Tutorial | Three first steps: fill the bag, sell, buy the Wood Shovel. Skippable and replayable | [Tutorial](docs/Tutorial.md) |
| Achievements | 12 lifetime goals with 62 tiers of coins | [Achievements](docs/Achievements.md) |
| Titles | 26 names to wear overhead, no stat bonus | [Titles](docs/Titles.md) |
| Collection | A book of every pet, material and vein found | [Collection](docs/Collection.md) |
| Treasures | 24 rare finds for a small museum, each with a short fact | [Treasures](docs/Treasures.md) |
| Leaderboards | Five global rankings, two of them weekly | [Leaderboards](docs/Leaderboards.md) |
| SeasonalEvents | Seven yearly events with correct Hebrew dates | [SeasonalEvents](docs/SeasonalEvents.md) |
| Trading | Safe item trades between two players | [Trading](docs/Trading.md) |

## Adding them to the game

Everything goes through one hub, `src/server/Systems.lua`. Copy `src/shared` and `src/server` into the matching Rojo folders, then make these edits. Names of the game's own functions are guesses where [CONTRACT.md](CONTRACT.md) says so.

**1. Create the hub** once, in the server start-up script:

```lua
local function part(rules, service)
	return { rules = require(Shared[rules]), service = require(Server[service]) }
end
local hub = require(Server.Systems).new({
	update = DataService.update,
	read = DataService.read, -- assumed name: returns the loaded profile or nil
	save = DataService.save,
	toast = function(player, text) Remotes.Toast:FireClient(player, text) end,
	feedback = function(player, payload) Remotes.Feedback:FireClient(player, payload) end,
	now = os.time,
}, {
	Tutorial = part("Tutorial", "TutorialService"),
	Achievements = part("Achievements", "AchievementsService"),
	Titles = part("Titles", "TitlesService"),
	Collection = part("Collection", "CollectionIndexService"),
	Treasures = part("Treasures", "TreasuresService"),
	SeasonalEvents = part("SeasonalEvents", "SeasonalEventsService"),
	-- Leaderboards and Trading need extra fields in the table above. Read their guides first.
})
```

Leave a line out and that system is off, so they can go live one at a time.

**2. Profile loading.** At the end of DataService's own sanitize step: `hub.sanitize(profile)`. The new fields must also survive any list of allowed fields DataService keeps.

**3. State snapshot.** Add `systems = hub.view(profile)`.

**4. Every update that matters** (dig, sell, buy, egg, merge, crate, rebirth, quest and chest claims). Call `record` last inside the update, and `announce` after it:

```lua
local results
DataService.update(player, function(draft)
	-- the game's own changes stay here
	results = hub.record(draft, { swings = 1, resources = mined, depth = deepest, vein = veinName })
end)
hub.announce(player, results)
```

The full list of facts is in [CONTRACT.md](CONTRACT.md#the-facts-table). Facts must come from the server.

**5. Joining and leaving.** `hub.join(player)` once the profile is loaded. `hub.leave(player)` before the final save and before the profile is released, also for each player in `BindToClose`.

**6. A loop:** `while true do task.wait(30) hub.tick() end`.

**7. The Action remote.** Before the existing routing: `if hub.handle(player, payload) then return end`. Keep the remote's own rate limit in front of it.

**8. Rebirth** must keep the new fields: `tutorial`, `achievements`, `titles`, `collection`, `treasures`, `season`, `ranks`, `trades`.

## Good to know

- An error in one system is printed once and skipped. It can't stop a dig, a sale or another system.
- A very full profile grows by about 1.7 KB, and each State snapshot by about 3.8 KB. If State is pushed on every swing, send `systems` only when it changed.
- Together the systems take about 35 microseconds per dig in the plain interpreter used for the tests.
- Collection pages, treasure sets and event steps pay for the player's rebirths at the moment of claiming, so waiting for a rebirth pays more coins. The share of the next rebirth's cost stays about the same. Achievements remember the rebirth count from when they were reached.
- All reward sizes are first guesses against the prices in the notes. They are plain numbers at the top of each shared module.

## Running the tests

`LUAU_DIR=/path/to/luau ./run-tests.sh`, or `./run-tests.sh Trading` for one. It needs the [Luau release](https://github.com/luau-lang/luau/releases) binaries `luau` and `luau-analyze`.
