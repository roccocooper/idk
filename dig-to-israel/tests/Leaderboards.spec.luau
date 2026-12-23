--!strict
local TestKit = require("./support/testkit")
local Leaderboards = require("../src/shared/Leaderboards")
local LeaderboardsService = require("../src/server/LeaderboardsService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local WEEK = 604_800
local MONDAY = Leaderboards.weekStart(3000)
local COINS, REBIRTHS = "live_coins", "live_rebirths"

test("weeks turn over on Monday 00:00 UTC", function()
	-- 2026-12-21 is a Monday.
	local monday = 1_797_811_200
	equal(Leaderboards.week(monday), Leaderboards.week(monday - 1) + 1)
	equal(Leaderboards.weekStart(Leaderboards.week(monday + 5 * 86400)), monday)
end)

test("record adds sales, keeps the best depth and ignores junk", function()
	local draft = TestKit.profile()
	Leaderboards.record(draft, { sellCoins = 64.9, depth = 30 }, MONDAY)
	Leaderboards.record(draft, { sellCoins = 100, depth = 20, rebirthed = true }, MONDAY)
	for _, junk in TestKit.garbage do
		Leaderboards.record(draft, junk, MONDAY)
		if type(junk) ~= "number" then
			Leaderboards.record(draft, { sellCoins = junk, depth = junk, rebirthed = if junk == true then nil else junk }, MONDAY)
		end
	end
	Leaderboards.record(draft, { sellCoins = 0 / 0, depth = math.huge }, MONDAY)
	Leaderboards.record(draft, { sellCoins = -50, depth = -1 }, MONDAY)
	local ranks = draft.ranks
	equal({ ranks.coins, ranks.weekCoins, ranks.depth, ranks.weekRebirths }, { 164, 164, 30, 1 })
end)

test("weekly totals roll over while the player stays online, and last week is still sent for an hour", function()
	local draft = TestKit.profile()
	Leaderboards.record(draft, { sellCoins = 500 }, MONDAY - 10)
	Leaderboards.record(draft, { sellCoins = 7 }, MONDAY + 10)
	local function valueOf(now: number, key: string): number?
		for _, entry in Leaderboards.entries(draft, now, true) do
			if entry.key == key then
				return entry.value
			end
		end
		return nil
	end
	equal(valueOf(MONDAY + 20, "live_weekCoins_3000"), 7)
	equal(valueOf(MONDAY + 20, "live_weekCoins_2999"), 500)
	equal(valueOf(MONDAY + 2 * 3600, "live_weekCoins_2999"), nil)
	equal(valueOf(MONDAY + 20, COINS), 507)
	-- Rolls over without a new dig as well.
	equal(valueOf(MONDAY + WEEK + 5, "live_weekCoins_3001"), nil)
end)

test("sanitize survives garbage and totals stay safe integers", function()
	for _, junk in TestKit.garbage do
		local saved = Leaderboards.sanitize({ depth = junk, coins = junk, week = junk, weekCoins = junk, last = junk })
		for _, value in { saved.depth, saved.coins, saved.week, saved.weekCoins, saved.weekRebirths } do
			truthy(Leaderboards.isValue(value))
		end
		equal(Leaderboards.sanitize(saved), saved)
		Leaderboards.sanitize(junk, junk, MONDAY)
	end
	local draft = TestKit.profile({ ranks = { coins = Leaderboards.MAX_VALUE } })
	Leaderboards.record(draft, { sellCoins = 1e12 }, MONDAY)
	equal(draft.ranks.coins, Leaderboards.MAX_VALUE)
end)

test("rows are sorted, share a rank on a tie, and drop junk, repeats and excluded players", function()
	local rows = Leaderboards.rows({
		{ userId = 1, value = 5 }, { userId = 2, value = 9 }, { userId = 3, value = 9 }, { userId = 2, value = 1 },
		{ userId = 4, value = 100 }, { userId = "5", value = 3 }, { userId = 6, value = 0 / 0 }, 7,
	}, { [4] = true })
	equal(rows, { { rank = 1, userId = 2, value = 9 }, { rank = 1, userId = 3, value = 9 }, { rank = 3, userId = 1, value = 5 } })
	equal(Leaderboards.rows("nope", {}), nil)
end)

test("Studio never shares a key with the live game", function()
	for _, board in Leaderboards.BOARDS do
		truthy(Leaderboards.boardKey(board, 1, nil) ~= Leaderboards.boardKey(board, 1, true))
	end
end)

-- Service. The fake board can fail, or wait until `game.release()` ---------------

local function setup(options: any?): any
	local opts: any = options or {}
	local game = TestKit.game()
	game.clock = MONDAY + 86400
	local store: { [string]: { [number]: number } } = {}
	local waiting: { thread } = {}
	local control: any = { game = game, store = store, submits = 0, tops = 0, fail = false, slow = false, allowed = true }
	local function pause()
		if control.slow then
			table.insert(waiting, coroutine.running())
			coroutine.yield()
		end
	end
	function control.release()
		local ready = waiting
		waiting = {}
		for _, thread in ready do
			truthy(coroutine.resume(thread))
		end
	end
	local deps = game.deps(Leaderboards)
	deps.live = true
	deps.excluded = opts.excluded
	deps.canSubmit = function()
		return control.allowed
	end
	deps.board = {
		submit = function(key: string, userId: number, value: number): boolean
			control.submits += 1
			pause()
			if control.fail then
				error("throttled")
			end
			store[key] = store[key] or {}
			store[key][userId] = value
			return true
		end,
		top = function(key: string, count: number): any
			control.tops += 1
			pause()
			if control.fail then
				return nil
			end
			local list = {}
			for userId, value in store[key] or {} do
				table.insert(list, { userId = userId, value = value })
			end
			table.sort(list, function(a: any, b: any)
				return a.value > b.value
			end)
			return table.move(list, 1, math.min(count, #list), 1, {})
		end,
	}
	control.service = LeaderboardsService.new(deps)
	control.player = game.player("Digger", TestKit.profile({ rebirths = 2, ranks = { coins = 900, depth = 50 } }))
	control.id = control.player.UserId
	function control.later(seconds: number)
		game.clock += seconds
		control.service.tick()
	end
	return control
end

test("service: submits on schedule, and only what changed", function()
	local c = setup()
	c.service.join(c.player)
	c.service.tick()
	equal(c.submits, 0, "too early")
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal({ c.store[COINS][c.id], c.store[REBIRTHS][c.id] }, { 900, 2 })
	local before = c.submits
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal(c.submits, before, "nothing changed")
	c.game.profiles[c.player].ranks.coins = 950
	c.later(10)
	equal(c.submits, before, "inside the interval")
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal(c.submits, before + 1)
	equal(c.store[COINS][c.id], 950)
end)

test("service: a failed submit is tried again later", function()
	local c = setup()
	c.service.join(c.player)
	c.fail = true
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal(c.store[COINS], nil)
	c.fail = false
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal(c.store[COINS][c.id], 900)
end)

test("service: a value that rises during a submit is sent next time", function()
	local c = setup()
	c.service.join(c.player)
	c.slow = true
	c.later(Leaderboards.SUBMIT_INTERVAL)
	c.game.profiles[c.player].ranks.coins = 5000
	c.slow = false
	c.release()
	equal(c.store[COINS][c.id], 900)
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal(c.store[COINS][c.id], 5000)
end)

test("service: leaving flushes the last scores, even in the middle of a submit", function()
	local c = setup()
	c.service.join(c.player)
	c.slow = true
	c.later(Leaderboards.SUBMIT_INTERVAL)
	c.game.profiles[c.player].ranks.coins = 7777
	c.service.leave(c.player)
	c.game.profiles[c.player] = nil -- released
	truthy(c.service.pending() > 0)
	c.slow = false
	c.release()
	equal(c.store[COINS][c.id], 7777)
	equal(c.service.pending(), 0)
end)

test("service: a failed goodbye is retried a few times, then dropped", function()
	local c = setup()
	c.service.join(c.player)
	c.fail = true
	c.service.leave(c.player)
	c.game.profiles[c.player] = nil
	for _ = 1, 10 do
		c.later(Leaderboards.SUBMIT_INTERVAL)
	end
	local before = c.submits
	c.later(Leaderboards.SUBMIT_INTERVAL)
	equal(c.submits, before)
end)

test("service: sessions that don't save, excluded players and Studio ids never submit", function()
	local c = setup()
	c.allowed = false
	c.service.join(c.player)
	c.later(Leaderboards.SUBMIT_INTERVAL)
	c.service.leave(c.player)
	equal(c.submits, 0)
	local banned = setup({ excluded = { setup().id } })
	banned.service.join(banned.player)
	banned.later(Leaderboards.SUBMIT_INTERVAL)
	equal(banned.submits, 0)
	local studio = setup()
	studio.player.UserId = -1
	studio.service.join(studio.player)
	studio.later(Leaderboards.SUBMIT_INTERVAL)
	equal(studio.submits, 0)
end)

test("service: refreshes never overlap", function()
	local c = setup()
	c.slow = true
	c.service.tick()
	c.service.tick()
	c.later(1000)
	equal(c.tops, 1)
end)

test("service: a failed refresh keeps the last good rows and says how old they are", function()
	local c = setup()
	c.store[COINS] = { [42] = 10 }
	c.service.tick()
	equal(c.service.board("coins").rows, { { rank = 1, userId = 42, value = 10 } })
	c.fail = true
	c.later(Leaderboards.REFRESH_INTERVAL)
	local board = c.service.board("coins")
	equal({ #board.rows, board.age, board.stale }, { 1, Leaderboards.REFRESH_INTERVAL, true })
	equal(#c.service.boards(), #Leaderboards.BOARDS)
	equal(c.service.board("nope"), nil)
end)

test("service: does nothing without a board adapter", function()
	local game = TestKit.game()
	local service = LeaderboardsService.new(game.deps(Leaderboards))
	local player = game.player("Digger", TestKit.profile())
	service.join(player)
	service.tick()
	service.leave(player)
	falsy(service.handle(player, { kind = "trade" }))
	equal(service.board("coins").rows, {})
end)

TestKit.finish("Leaderboards")
