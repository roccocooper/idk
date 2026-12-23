# Leaderboards

Five global top-10 lists: most rebirths, deepest dig, most coins from selling, and the last two again for this week (rebirths and coins). Weeks start Monday 00:00 UTC. The game already has a rebirth board per server; this one spans all servers.

## Decide this first

The game's rule is one DataStore writer. Rankings need Roblox's `OrderedDataStore`, which is a **second store**. It holds only copies of scores, never progress, and nothing is ever read back into a profile. If that is not acceptable, leave this system out. The hub skips it when there is no `board`.

## Saved field: `ranks`

`depth`, `coins`, `week`, `weekCoins`, `weekRebirths` and last week's totals. Counting starts when the system goes live, except for rebirths and best depth, which the profile already has.

## Wiring

Facts used: `sellCoins`, `depth`, `rebirthed`. Add the part `Leaderboards = part("Leaderboards", "LeaderboardsService")` and these fields to the hub's table:

```lua
live = game.PlaceId == LIVE_PLACE_ID and not RunService:IsStudio(), -- anything else writes to "studio_" keys
canSubmit = function(player) return DataService.isPersistent(player) end, -- assumed: false for a fallback profile
excluded = { 1234567 }, -- user ids of the team, optional
board = {
	submit = function(key, userId, value)
		DataStoreService:GetOrderedDataStore(key):UpdateAsync(tostring(userId), function(old)
			return if old and old >= value then nil else value
		end)
		return true
	end,
	top = function(key, count)
		local rows = {}
		for _, entry in DataStoreService:GetOrderedDataStore(key):GetSortedAsync(false, count):GetCurrentPage() do
			table.insert(rows, { userId = tonumber(entry.key), value = entry.value })
		end
		return rows
	end,
},
```

Both may yield or error; the service handles that and tries again. This block has never run against Roblox.

- Show a board with `hub.service("Leaderboards").board("rebirths")`. It returns `title`, `unit`, `rows` (`rank`, `userId`, `value`), `ageText` and `stale`. It never waits. Get names with `UserService:GetUserInfosByUserIdsAsync`.
- In `BindToClose`, after `hub.leave`, wait while `hub.service("Leaderboards").pending() > 0`, for at most a few seconds.
- The player's own numbers are in `systems.ranks`.

## Traffic

Each player sends changed scores at most every 2 minutes, and each server reads the lists every 5 minutes. That is at most 2.5 writes per player per minute and 1 list read per server per minute. Roblox allows a server 30 + 5 writes per player and 5 + 2 list reads per player each minute ([limits](https://create.roblox.com/docs/cloud-services/data-stores/error-codes-and-limits), read December 2026). `UpdateAsync` uses the read budget as well.

A weekly key is a new store each week. Old ones stay until someone deletes them.
