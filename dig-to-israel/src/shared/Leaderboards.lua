--!strict
-- Rules for the global rankings: board list, week maths, the saved `ranks` field.
local Leaderboards = {}

export type BoardId = "rebirths" | "depth" | "coins" | "weekRebirths" | "weekCoins"
export type Board = { id: BoardId, title: string, unit: string, weekly: boolean }
export type LastWeek = { week: number, coins: number, rebirths: number }
export type Ranks = {
	depth: number,
	coins: number,
	week: number,
	weekCoins: number,
	weekRebirths: number,
	last: LastWeek?,
}
export type Entry = { key: string, value: number }
export type Row = { rank: number, userId: number, value: number }

Leaderboards.FIELD = "ranks"
Leaderboards.MAX_VALUE = 9_007_199_254_740_991 -- 2^53 - 1
Leaderboards.MAX_DEPTH = 1600
Leaderboards.MAX_SALE = 1e12
Leaderboards.SHOWN = 10
Leaderboards.MAX_PAGE = 100 -- largest page GetSortedAsync accepts
Leaderboards.SUBMIT_INTERVAL = 120
Leaderboards.REFRESH_INTERVAL = 300
Leaderboards.REFRESH_RETRY = 120
-- Last week's final totals are still sent for this long after Monday 00:00 UTC.
Leaderboards.LAST_WEEK_GRACE = 3600

-- No weekly depth board: the ground ends at 1600 studs, so most of it would be ties.
Leaderboards.BOARDS = {
	{ id = "rebirths", title = "Most Rebirths", unit = "rebirths", weekly = false },
	{ id = "depth", title = "Deepest Diggers", unit = "studs", weekly = false },
	{ id = "coins", title = "Top Sellers", unit = "coins", weekly = false },
	{ id = "weekRebirths", title = "Rebirths This Week", unit = "rebirths", weekly = true },
	{ id = "weekCoins", title = "Top Sellers This Week", unit = "coins", weekly = true },
} :: { Board }

local WEEK = 604_800
local FIRST_MONDAY = 345_600 -- 1970-01-05 00:00 UTC

-- Anything that is not a finite, non-negative number counts as 0.
local function whole(value: any, max: number): number
	if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge then
		return 0
	end
	return math.min(math.floor(value), max)
end

local function add(total: number, more: number): number
	return math.min(total + more, Leaderboards.MAX_VALUE)
end

function Leaderboards.isValue(value: any): boolean
	return type(value) == "number" and value >= 0 and value <= Leaderboards.MAX_VALUE and value == math.floor(value)
end

function Leaderboards.isUserId(value: any): boolean
	return Leaderboards.isValue(value) and value > 0
end

function Leaderboards.week(now: number): number
	return math.floor((now - FIRST_MONDAY) / WEEK)
end

function Leaderboards.weekStart(week: number): number
	return FIRST_MONDAY + week * WEEK
end

function Leaderboards.findBoard(id: any): Board?
	for _, board in Leaderboards.BOARDS do
		if board.id == id then
			return board
		end
	end
	return nil
end

-- `live` must be exactly true to reach the live boards; anything else is Studio.
function Leaderboards.boardKey(board: Board, week: number, live: boolean?): string
	local key = (if live == true then "live_" else "studio_") .. board.id
	return if board.weekly then `{key}_{week}` else key
end

function Leaderboards.default(): Ranks
	return { depth = 0, coins = 0, week = 0, weekCoins = 0, weekRebirths = 0 }
end

-- With `now`, also moves the weekly totals on to the current week.
function Leaderboards.sanitize(raw: any, profile: any?, now: number?): Ranks
	local ranks = Leaderboards.default()
	local max = Leaderboards.MAX_VALUE
	if type(raw) == "table" then
		ranks.depth = whole(raw.depth, Leaderboards.MAX_DEPTH)
		ranks.coins = whole(raw.coins, max)
		ranks.week = whole(raw.week, max)
		ranks.weekCoins = whole(raw.weekCoins, max)
		ranks.weekRebirths = whole(raw.weekRebirths, max)
		local last = raw.last
		if type(last) == "table" and whole(last.week, max) > 0 then
			ranks.last = {
				week = whole(last.week, max),
				coins = whole(last.coins, max),
				rebirths = whole(last.rebirths, max),
			}
		end
	end
	if type(profile) == "table" then
		ranks.depth = math.max(ranks.depth, whole(profile.bestDepth, Leaderboards.MAX_DEPTH))
	end
	if now then
		local week = Leaderboards.week(now)
		-- Server clocks differ a little, so a save one week ahead is kept as it is.
		if ranks.week ~= week and ranks.week ~= week + 1 then
			ranks.last = if ranks.week == week - 1
				then { week = ranks.week, coins = ranks.weekCoins, rebirths = ranks.weekRebirths }
				else nil
			ranks.week, ranks.weekCoins, ranks.weekRebirths = week, 0, 0
		end
	end
	return ranks
end

-- Never has news for the player, so it always returns nil.
function Leaderboards.record(draft: any, facts: any, now: number): nil
	if type(draft) ~= "table" then
		return nil
	end
	local ranks = Leaderboards.sanitize(draft[Leaderboards.FIELD], draft, now)
	if type(facts) == "table" then
		ranks.depth = math.max(ranks.depth, whole(facts.depth, Leaderboards.MAX_DEPTH))
		local sold = whole(facts.sellCoins, Leaderboards.MAX_SALE)
		ranks.coins = add(ranks.coins, sold)
		ranks.weekCoins = add(ranks.weekCoins, sold)
		if facts.rebirthed == true then
			ranks.weekRebirths = add(ranks.weekRebirths, 1)
		end
	end
	draft[Leaderboards.FIELD] = ranks
	return nil
end

-- What this player should have on each board right now. Zeroes are left out.
function Leaderboards.entries(profile: any, now: number, live: boolean?): { Entry }
	local entries: { Entry } = {}
	if type(profile) ~= "table" then
		return entries
	end
	local ranks = Leaderboards.sanitize(profile[Leaderboards.FIELD], profile, now)
	local values: { [string]: number } = {
		rebirths = whole(profile.rebirths, Leaderboards.MAX_VALUE),
		depth = ranks.depth,
		coins = ranks.coins,
		weekRebirths = ranks.weekRebirths,
		weekCoins = ranks.weekCoins,
	}
	local function put(board: Board, week: number, value: number)
		if value > 0 then
			table.insert(entries, { key = Leaderboards.boardKey(board, week, live), value = value })
		end
	end
	for _, board in Leaderboards.BOARDS do
		put(board, ranks.week, values[board.id])
	end
	local last = ranks.last
	local week = Leaderboards.week(now)
	if last and last.week == week - 1 and now - Leaderboards.weekStart(week) < Leaderboards.LAST_WEEK_GRACE then
		put(Leaderboards.findBoard("weekRebirths") :: Board, last.week, last.rebirths)
		put(Leaderboards.findBoard("weekCoins") :: Board, last.week, last.coins)
	end
	return entries
end

-- Turns an adapter answer into rows to show, or nil when it is not a list at all.
-- Equal values share a rank.
function Leaderboards.rows(raw: any, excluded: { [number]: boolean }): { Row }?
	if type(raw) ~= "table" then
		return nil
	end
	local found: { { userId: number, value: number, order: number } } = {}
	local seen: { [number]: boolean } = {}
	for order, item in ipairs(raw :: { any }) do
		if type(item) == "table" and Leaderboards.isUserId(item.userId) and Leaderboards.isValue(item.value) then
			if not excluded[item.userId] and not seen[item.userId] then
				seen[item.userId] = true
				table.insert(found, { userId = item.userId, value = item.value, order = order })
			end
		end
	end
	table.sort(found, function(a: any, b: any)
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a.order < b.order
	end)
	local rows: { Row } = {}
	for index = 1, math.min(#found, Leaderboards.SHOWN) do
		local item = found[index]
		local above = rows[index - 1]
		local rank = if above and above.value == item.value then above.rank else index
		table.insert(rows, { rank = rank, userId = item.userId, value = item.value })
	end
	return rows
end

function Leaderboards.ageText(age: number?): string
	if not age then
		return "Scores are on their way!"
	elseif age < 60 then
		return "Updated just now"
	elseif age < 3600 then
		return `Updated {math.floor(age / 60)} min ago`
	end
	return `Updated {math.floor(age / 3600)} h ago`
end

-- The player's own numbers for the State snapshot.
function Leaderboards.view(profile: any, now: number): any
	local source = if type(profile) == "table" then profile else {}
	local ranks = Leaderboards.sanitize(source[Leaderboards.FIELD], source, now)
	return {
		rebirths = whole(source.rebirths, Leaderboards.MAX_VALUE),
		depth = ranks.depth,
		coins = ranks.coins,
		weekRebirths = ranks.weekRebirths,
		weekCoins = ranks.weekCoins,
		weekEndsAt = Leaderboards.weekStart(ranks.week + 1),
	}
end

return Leaderboards
