--!strict
local TestKit = require("./support/testkit")
local Trading = require("../src/shared/Trading")
local TradingService = require("../src/server/TradingService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local DOVE, LION, KIPPAH, ARK = "pet:Dove:Common", "pet:Lion:Mythical", "hat:Kippah:Common", "gearPack:Ark:Rare"
local TOOL = "tool:Wood Shovel:Common"
local NOW = 1_800_000_000

-- Everything a player owns, counting items parked in a trade that isn't finished.
local function wealth(profile: any, into: { [string]: number })
	local function add(items: any)
		for key, count in items do
			into[key] = (into[key] or 0) + count
		end
	end
	add(profile.items)
	for _, hold in Trading.sanitize(profile.trades).open do
		add(if hold.state == "due" then hold.got else hold.gave)
	end
end

local function totals(profiles: { any }): { [string]: number }
	local sum: { [string]: number } = {}
	for _, profile in profiles do
		wealth(profile, sum)
	end
	return sum
end

-- State machine ---------------------------------------------------------------

local function opened(): any
	local session = Trading.new("t", 1, 2, NOW)
	equal(Trading.accept(session, 2, 1, NOW), nil)
	return session
end

test("only the player who was asked can accept, and only in time", function()
	local session = Trading.new("t", 1, 2, NOW)
	equal(Trading.accept(session, 1, 1, NOW), "failed")
	equal(Trading.accept(session, 3, 1, NOW), "failed")
	equal(Trading.accept(session, 2, 1, NOW + Trading.REQUEST_SECONDS), "expired")
	equal(Trading.accept(session, 2, 1, NOW), nil)
	equal(session.phase, "open")
end)

test("changing an offer clears locks and confirms, makes old clicks stale and starts a cooldown", function()
	local session = opened()
	local later = NOW + 10
	Trading.offer(session, 1, session.rev, { [LION] = 1 }, NOW)
	equal(Trading.lock(session, 1, session.rev, later), nil)
	equal(Trading.lock(session, 2, session.rev, later), nil)
	equal(Trading.confirm(session, 2, session.rev, later), nil)
	local seen = session.rev
	equal(Trading.offer(session, 1, seen, { [DOVE] = 1 }, later), nil)
	equal({ session.locked, session.confirmed }, { { false, false }, { false, false } })
	equal(Trading.confirm(session, 2, seen, later), "stale")
	equal(Trading.lock(session, 2, session.rev, later), "cooldown")
	equal(Trading.confirm(session, 2, session.rev, later + 10), "notLocked")
end)

test("two empty offers can't be locked, and closing happens once", function()
	local session = opened()
	equal(Trading.lock(session, 1, session.rev, NOW + 10), "empty")
	truthy(Trading.close(session, "cancelled"))
	falsy(Trading.close(session, "left"))
	equal(session.reason, "cancelled")
end)

test("each player sees their own side, and an outsider sees nothing", function()
	local session = opened()
	Trading.offer(session, 1, session.rev, { [LION] = 1 }, NOW)
	equal(Trading.view(session, 1).yourOffer, { [LION] = 1 })
	equal(Trading.view(session, 2).theirOffer, { [LION] = 1 })
	truthy(Trading.view(session, 1).youGetNothing)
	equal(Trading.view(session, 9), nil)
	Trading.view(session, 1).yourOffer[DOVE] = 5
	equal(session.offers[1], { [LION] = 1 }, "the view is a copy")
end)

test("offers from the client are checked whole", function()
	equal(Trading.cleanOffer({ [DOVE] = 2, [ARK] = 1 }), { [DOVE] = 2, [ARK] = 1 })
	for _, bad in {
		{ [DOVE] = 0 }, { [DOVE] = -1 }, { [DOVE] = 1.5 }, { [DOVE] = 0 / 0 }, { [DOVE] = math.huge }, { [DOVE] = 100 },
		{ [DOVE] = "1" }, { [TOOL] = 1 }, { coins = 1 }, { DOVE }, { ["pet:Dove:Shiny"] = 1 }, { ["pet::Common"] = 1 },
	} :: { any } do
		equal(Trading.cleanOffer(bad), nil)
	end
	local many = {}
	for index = 1, Trading.OFFER_KEYS + 1 do
		many[`pet:P{index}:Common`] = 1
	end
	equal(Trading.cleanOffer(many), nil)
end)

test("an equipped item needs a spare, and caps count the whole trade", function()
	local profile = TestKit.profile({ items = { [DOVE] = 1, [LION] = 98 }, pet = DOVE })
	equal(Trading.check(profile, { [DOVE] = 1 }, {}), "equipped")
	profile.items[DOVE] = 2
	equal(Trading.check(profile, { [DOVE] = 1 }, {}), nil)
	equal(Trading.check(profile, { [DOVE] = 3 }, {}), "gone")
	equal(Trading.check(profile, {}, { [LION] = 1 }), nil)
	equal(Trading.check(profile, {}, { [LION] = 2 }), "full")
	local packed = { [DOVE] = 1 }
	for index = 1, 79 do
		packed[`pet:P{index}:Common`] = 1
	end
	local full = TestKit.profile({ items = packed })
	equal(Trading.check(full, {}, { [LION] = 1 }), "full")
	equal(Trading.check(full, { [DOVE] = 1 }, { [LION] = 1 }), nil, "one out, one in")
end)

test("sanitize survives garbage and never drops a hold it can read", function()
	for _, junk in TestKit.garbage do
		equal(Trading.sanitize(junk).open, {})
		equal(Trading.sanitize({ open = junk, done = junk, off = junk }).done, {})
		equal(Trading.sanitize({ open = { junk }, done = { junk } }), { off = false, open = {}, done = {} })
	end
	local hold = { id = "a", at = 1, with = 2, gave = { [DOVE] = 1 }, got = {}, state = "nonsense" }
	local saved = Trading.sanitize({ open = { hold, hold } })
	equal(#saved.open, 1, "a repeated id is one trade")
	equal(saved.open[1].state, "held")
	equal(Trading.sanitize(saved), saved)
end)

-- Service ---------------------------------------------------------------------

type World = any

local function world(itemsA: any, itemsB: any): World
	local w: World = { game = TestKit.game(), trades = {}, canTrade = true }
	local game = w.game
	w.deps = game.deps(Trading)
	w.deps.canTrade = function()
		return w.canTrade
	end
	w.a = game.player("Ana", TestKit.profile({ items = itemsA }))
	w.b = game.player("Boaz", TestKit.profile({ items = itemsB }))
	w.service = TradingService.new(w.deps)
	w.service.join(w.a)
	w.service.join(w.b)
	local function current(player: any): any
		for index = #game.feedbacks, 1, -1 do
			if game.feedbacks[index].player == player then
				return game.feedbacks[index].payload.trade
			end
		end
		return nil
	end
	w.view = current
	function w.send(player: any, op: string, extra: any?)
		local seen = current(player)
		local payload: any = { kind = "trade", op = op, id = seen and seen.id, rev = seen and seen.rev }
		for key, value in extra or {} do
			payload[key] = value
		end
		truthy(w.service.handle(player, payload))
	end
	-- Brings a trade up to the point where one confirm is missing.
	function w.ready(offerA: any, offerB: any)
		w.send(w.a, "request", { target = w.b.UserId })
		w.send(w.b, "accept")
		w.send(w.a, "offer", { items = offerA })
		w.send(w.b, "offer", { items = offerB })
		game.clock += 10
		w.send(w.a, "lock")
		w.send(w.b, "lock")
		w.send(w.a, "confirm")
	end
	function w.items(player: any): any
		return game.profiles[player].items
	end
	return w
end

test("service: a whole trade swaps the items and tells both players", function()
	local w = world({ [LION] = 1, [DOVE] = 3 }, { [KIPPAH] = 2 })
	w.ready({ [LION] = 1 }, { [KIPPAH] = 1 })
	equal(w.items(w.a), { [LION] = 1, [DOVE] = 3 }, "nothing moves before both confirm")
	w.send(w.b, "confirm")
	equal(w.items(w.a), { [DOVE] = 3, [KIPPAH] = 1 })
	equal(w.items(w.b), { [LION] = 1, [KIPPAH] = 1 })
	equal(w.view(w.a).reason, "done")
	equal(Trading.status(w.game.profiles[w.a]).waiting, {})
	truthy(Trading.sanitize(w.game.profiles[w.a].trades).done[1].settled)
	w.send(w.b, "confirm")
	equal(w.items(w.b), { [LION] = 1, [KIPPAH] = 1 }, "a late click does nothing")
end)

test("service: items sold between lock and confirm stop the trade", function()
	local w = world({ [LION] = 1 }, { [KIPPAH] = 1 })
	w.ready({ [LION] = 1 }, { [KIPPAH] = 1 })
	w.game.profiles[w.a].items = {}
	w.send(w.b, "confirm")
	equal(w.items(w.b), { [KIPPAH] = 1 })
	equal(w.view(w.a).phase, "open")
end)

test("service: a failed cloud save gives everything back", function()
	local w = world({ [LION] = 1 }, { [KIPPAH] = 1 })
	w.ready({ [LION] = 1 }, { [KIPPAH] = 1 })
	w.game.saveResult = false
	w.send(w.b, "confirm")
	equal({ w.items(w.a), w.items(w.b) }, { { [LION] = 1 }, { [KIPPAH] = 1 } })
	equal(w.view(w.b).reason, "save")
	equal(Trading.status(w.game.profiles[w.a]).waiting, {})
end)

test("service: cancelling, leaving or timing out while the profiles save gives everything back", function()
	for _, how in { "cancel", "leave", "expire" } do
		local w = world({ [LION] = 1 }, { [KIPPAH] = 1 })
		w.ready({ [LION] = 1 }, { [KIPPAH] = 1 })
		w.deps.save = function(): boolean
			coroutine.yield()
			return true
		end
		local seen = w.view(w.b)
		local thread = coroutine.create(function()
			w.service.handle(w.b, { kind = "trade", op = "confirm", id = seen.id, rev = seen.rev })
		end)
		truthy(coroutine.resume(thread))
		equal(w.items(w.a), {}, "held while saving")
		if how == "cancel" then
			w.send(w.a, "cancel")
		elseif how == "leave" then
			w.service.leave(w.a)
		else
			w.game.clock += Trading.SAVE_SECONDS
			w.service.tick()
		end
		while coroutine.status(thread) ~= "dead" do
			truthy(coroutine.resume(thread))
		end
		equal({ w.items(w.a), w.items(w.b) }, { { [LION] = 1 }, { [KIPPAH] = 1 } }, how)
	end
end)

test("service: when the second half can't be paid, the first is undone", function()
	local w = world({ [LION] = 1 }, { [KIPPAH] = 1 })
	w.ready({ [LION] = 1 }, { [KIPPAH] = 1 })
	local real, calls = w.deps.update, 0
	w.deps.update = function(player: any, mutator: any)
		calls += 1
		if calls == 4 then -- hold, hold, commit, then this one
			error("DataService said no")
		end
		real(player, mutator)
	end
	w.send(w.b, "confirm")
	equal({ w.items(w.a), w.items(w.b) }, { { [LION] = 1 }, { [KIPPAH] = 1 } })
end)

test("service: sessions that don't save, blocked requests and self trades are refused", function()
	local w = world({ [LION] = 1 }, {})
	w.canTrade = false
	w.send(w.a, "request", { target = w.b.UserId })
	w.canTrade = true
	w.send(w.b, "requests", { on = false })
	w.send(w.a, "request", { target = w.b.UserId })
	w.send(w.a, "request", { target = w.a.UserId })
	equal(w.view(w.a), nil)
	w.game.clock += 10
	w.send(w.b, "requests", { on = true })
	w.send(w.a, "request", { target = w.b.UserId })
	equal(w.view(w.a).phase, "request")
end)

test("service: request spam is limited, and a decline buys a minute of peace", function()
	local w = world({}, {})
	for _ = 1, 40 do
		w.send(w.a, "request", { target = w.b.UserId })
		w.send(w.b, "cancel")
	end
	local asked = 0
	for _, toast in w.game.toasts do
		asked += if string.find(toast.text, "wants to trade", 1, true) then 1 else 0
	end
	equal(asked, 1)
end)

-- Crashes ---------------------------------------------------------------------
-- Runs a trade and keeps every cloud save. Then restarts the game from each possible pair of saves.

test("after a crash at any save, the pair ends up with the trade done or undone, never copied or lost", function()
	local before = { [LION] = 1, [DOVE] = 3, [KIPPAH] = 2 }
	local outcomes = { swapped = 0, undone = 0 }
	for order = 1, 2 do
		local w = world({ [LION] = 1, [DOVE] = 3 }, { [KIPPAH] = 2 })
		local cloud: any = { [w.a] = TestKit.copy(w.game.profiles[w.a]), [w.b] = TestKit.copy(w.game.profiles[w.b]) }
		local moments = {}
		local function snapshot()
			table.insert(moments, { a = TestKit.copy(cloud[w.a]), b = TestKit.copy(cloud[w.b]) })
		end
		snapshot()
		local function write(player: any)
			cloud[player] = TestKit.copy(w.game.profiles[player])
			snapshot()
		end
		w.deps.save = function(player: any): boolean
			write(player)
			return true
		end
		-- Autosaves can land after any update, for either player.
		local real = w.deps.update
		w.deps.update = function(player: any, mutator: any)
			real(player, mutator)
			write(if order == 1 then player elseif player == w.a then w.b else w.a)
		end
		w.ready({ [LION] = 1 }, { [KIPPAH] = 1 })
		w.send(w.b, "confirm")
		equal(w.view(w.a).reason, "done")
		for index, moment in moments do
			local again = TestKit.game()
			local deps = again.deps(Trading)
			deps.canTrade = function()
				return true
			end
			local a, b = again.player("Ana", moment.a), again.player("Boaz", moment.b)
			local service = TradingService.new(deps)
			service.join(if order == 1 then a else b)
			service.join(if order == 1 then b else a)
			service.tick()
			equal(totals({ again.profiles[a], again.profiles[b] }), before, `crash {index}, order {order}`)
			equal(Trading.status(again.profiles[a]).waiting, {})
			equal(Trading.status(again.profiles[b]).waiting, {})
			if again.profiles[b].items[LION] then
				outcomes.swapped += 1
				equal(again.profiles[a].items[KIPPAH], 1)
			else
				outcomes.undone += 1
				equal(again.profiles[a].items[LION], 1)
			end
		end
	end
	truthy(outcomes.swapped > 0 and outcomes.undone > 0, "both endings were seen")
end)

-- Random play -----------------------------------------------------------------

test("thousands of random and hostile actions never create, destroy or overfill anything", function()
	local seed = 12345
	local function random(max: number): number
		seed = (seed * 1103515245 + 12345) % 2 ^ 31
		return seed // 65536 % max + 1
	end
	local keys = { DOVE, LION, KIPPAH, ARK, TOOL }
	local ops = { "request", "request", "accept", "accept", "offer", "offer", "lock", "lock", "lock", "confirm", "confirm", "confirm", "cancel" }
	local completed = 0
	for round = 1, 60 do
		local game = TestKit.game()
		local deps = game.deps(Trading)
		deps.canTrade = function()
			return true
		end
		local realUpdate = deps.update
		deps.update = function(player: any, mutator: any)
			if random(60) == 1 then
				error("update failed")
			end
			realUpdate(player, mutator)
		end
		deps.save = function(): boolean
			if random(3) == 1 then
				coroutine.yield()
			end
			return random(12) > 1
		end
		local service = TradingService.new(deps)
		local players = {}
		for index, name in { "A", "Bo", "Cam" } do
			local items = {}
			for _, key in keys do
				items[key] = random(99)
			end
			for extra = 1, random(76) do
				items[`pet:X{index}N{extra}:Common`] = 1
			end
			local player = game.player(name, TestKit.profile({ items = items, pet = DOVE }))
			table.insert(players, player)
			service.join(player)
		end
		local function everything(): { [string]: number }
			return totals({ game.profiles[players[1]], game.profiles[players[2]], game.profiles[players[3]] })
		end
		local start = everything()
		local threads: { thread } = {}
		local function run(job: () -> ())
			local thread = coroutine.create(job)
			local ok, problem = coroutine.resume(thread)
			truthy(ok, problem)
			if coroutine.status(thread) == "suspended" then
				table.insert(threads, thread)
			end
		end
		for _ = 1, 250 do
			local player = players[random(3)]
			local trade: any = nil
			for index = #game.feedbacks, 1, -1 do
				if game.feedbacks[index].player == player and game.feedbacks[index].payload.trade then
					trade = game.feedbacks[index].payload.trade
					break
				end
			end
			local offer = {}
			for _ = 1, random(3) do
				offer[keys[random(4)]] = random(4)
			end
			-- Mostly the sensible next click, sometimes any click at all.
			local op = ops[random(#ops)]
			if random(5) > 1 then
				if not trade or trade.phase == "closed" then
					op = "request"
				elseif trade.phase == "request" then
					op = "accept"
				elseif next(trade.yourOffer) == nil then
					op = "offer"
				else
					op = if trade.youLocked then "confirm" else "lock"
				end
			end
			local payload: any = {
				kind = "trade", op = op, target = players[random(3)].UserId, items = offer,
				id = trade and trade.id, rev = trade and trade.rev,
			}
			local twist = random(40)
			if twist == 1 then
				payload.rev = TestKit.garbage[random(#TestKit.garbage)]
			elseif twist == 2 then
				payload.items = TestKit.garbage[random(#TestKit.garbage)]
			elseif twist == 3 then
				payload.target = TestKit.garbage[random(#TestKit.garbage)]
			elseif twist == 4 then
				payload.items = { [TOOL] = 1 }
			elseif twist == 5 then
				run(function()
					service.leave(player)
					service.join(player)
				end)
			end
			run(function()
				service.handle(player, payload)
			end)
			game.clock += random(3) - 1
			if random(10) == 1 then
				run(service.tick)
			end
			if #threads > 0 and random(2) == 1 then
				local thread = table.remove(threads, random(#threads)) :: thread
				truthy(coroutine.resume(thread))
				if coroutine.status(thread) == "suspended" then
					table.insert(threads, thread)
				end
			end
			equal(everything(), start, `round {round}`)
			for _, each in players do
				local count = 0
				for _, stack in game.profiles[each].items do
					count += 1
					truthy(stack >= 1 and stack <= 99, "stack size")
				end
				truthy(count <= 80, "item keys")
				truthy((game.profiles[each].items[DOVE] or 0) >= 1, "the equipped pet stays")
			end
		end
		for _, each in game.toasts do
			completed += if string.find(each.text, "Trade complete", 1, true) then 1 else 0
		end
	end
	print(`     random play finished {completed // 2} trades`)
	truthy(completed > 100, "the test really trades")
end)

test("service: garbage payloads and strangers change nothing", function()
	local w = world({ [LION] = 1 }, {})
	for _, junk in TestKit.garbage do
		falsy(w.service.handle(w.a, junk))
		truthy(w.service.handle(w.a, { kind = "trade", op = junk, id = junk, target = junk, on = junk }))
	end
	truthy(w.service.handle({ Name = "Stranger", UserId = 5 }, { kind = "trade", op = "request", target = 1 }))
	equal(w.items(w.a), { [LION] = 1 })
end)

TestKit.finish("Trading")
