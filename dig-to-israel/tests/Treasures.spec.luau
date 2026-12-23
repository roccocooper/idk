--!strict
local TestKit = require("./support/testkit")
local Treasures = require("../src/shared/Treasures")
local TreasuresService = require("../src/server/TreasuresService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local NOW = 1_800_000_000
local SWING = { swings = 1, depth = 10 }

local function always(): number
	return 0
end
local function never(): number
	return 0.999999
end

local function foundAll(layerIds: { string }?): { [string]: number }
	local found: { [string]: number } = {}
	for _, layer in Treasures.Layers do
		if not layerIds or table.find(layerIds, layer.id) then
			for _, piece in layer.pieces do
				found[piece.id] = 1
			end
		end
	end
	return found
end

local function museum(fields: { [string]: any }): any
	local state: any = Treasures.default()
	for key, value in fields do
		state[key] = value
	end
	return state
end

local function withMuseum(fields: { [string]: any }, overrides: { [string]: any }?): any
	local profile = TestKit.profile(overrides)
	profile.treasures = museum(fields)
	return profile
end

local function claimMessage(set: any): any
	return { kind = "claimTreasureSet", set = set }
end

local function setup(profile: any, grantTitle: any?): (any, any, any)
	local game = TestKit.game()
	local deps = game.deps(Treasures)
	deps.grantTitle = grantTitle
	return game, TreasuresService.new(deps), game.player("Digger", profile)
end

-- Data ------------------------------------------------------------------------

test("24 finds, four per layer, unique ids, no id shared with a set", function()
	local seen: { [string]: boolean } = { [Treasures.ALL] = true }
	equal(#Treasures.Layers, 6)
	for _, layer in Treasures.Layers do
		equal(#layer.pieces, 4, layer.id)
		for _, piece in layer.pieces do
			falsy(seen[piece.id], piece.id)
			seen[piece.id] = true
			truthy(piece.weight > 0 and #piece.name > 0 and #piece.fact > 0 and #piece.fact <= 90, piece.id)
		end
	end
	equal(Treasures.TOTAL, 24)
end)

test("layers change at the exact depth and bad depths have no layer", function()
	local function at(depth: any): any
		local layer = Treasures.layerAt(depth)
		return layer and layer.id
	end
	equal({ at(0), at(199.9), at(200), at(440), at(720), at(1040), at(1319), at(1320), at(1600), at(5000) },
		{ "Topsoil", "Topsoil", "Clay", "Stone", "DeepRock", "MagmaCore", "MagmaCore", "Israel", "Israel", "Israel" })
	for _, bad in { -1, 0 / 0, math.huge, "10", {} } :: { any } do
		equal(at(bad), nil)
	end
	equal(at(nil), nil)
end)

-- Saved field -----------------------------------------------------------------

test("sanitize survives garbage at every level", function()
	for _, junk in TestKit.garbage do
		equal(Treasures.sanitize(junk), Treasures.default())
		local state = Treasures.sanitize({ found = junk, claimed = junk, wait = junk, last = junk })
		equal(state.found, {})
		equal(state.claimed, {})
		truthy(state.wait >= 0 and state.wait <= Treasures.PITY, "wait")
		truthy(state.last >= 0 and state.last < math.huge, "last")
		local inner = Treasures.sanitize({ found = { OilLamp = junk }, claimed = { Clay = junk } })
		for _, count in inner.found do
			truthy(count >= 1 and count <= 1e6 and count % 1 == 0, "count")
		end
	end
	equal(Treasures.sanitize(nil), Treasures.default())
end)

test("sanitize keeps known progress, drops unknown ids and is stable", function()
	local raw = { found = { OilLamp = 3, Spaceship = 2, ScrollJar = 2.7 }, claimed = { Clay = true, All = true, Moon = true }, wait = 90, last = NOW, extra = 1 }
	local state = Treasures.sanitize(raw)
	-- Clay stays claimed even though its pieces are missing: a lost piece must not allow a second prize.
	equal(state, { found = { OilLamp = 3, ScrollJar = 2 }, claimed = { Clay = true, All = true }, wait = 90, last = NOW })
	equal(Treasures.sanitize(state), state)
end)

-- Finding -----------------------------------------------------------------------

test("updates that are not a dig change nothing", function()
	local profile = TestKit.profile()
	local before = TestKit.copy(profile)
	local cases = { {}, { sellCoins = 50 }, { swings = 0, depth = 10 }, { swings = 1 }, { swings = 0 / 0, depth = 10 }, { swings = 1, depth = 0 / 0 }, { depth = 10 } } :: { any }
	for _, facts in cases do
		equal(Treasures.record(profile, facts, NOW, always), nil)
	end
	equal(Treasures.record(profile, nil, NOW, always), nil)
	equal(Treasures.record(profile, SWING, 0 / 0, always), nil)
	equal(profile, before)
end)

test("no find before the minimum gap, even with perfect luck", function()
	local profile = TestKit.profile()
	local seconds = 0
	local result: any = nil
	while not result do
		seconds += 1
		result = Treasures.record(profile, SWING, NOW + seconds, always)
	end
	-- The very first swing counts as MAX_STEP seconds, because there is no earlier swing to measure from.
	equal(seconds, Treasures.MIN_GAP - Treasures.MAX_STEP + 1)
	equal(profile.treasures.wait, 0)
	equal(Treasures.record(profile, SWING, NOW + seconds + 1, always), nil)
end)

test("the worst luck still finds something at the pity limit", function()
	local profile = TestKit.profile()
	local seconds = 0
	local result: any = nil
	while not result and seconds < 10000 do
		seconds += 1
		result = Treasures.record(profile, SWING, NOW + seconds, never)
	end
	equal(seconds, Treasures.PITY - Treasures.MAX_STEP + 1)
end)

test("standing still or a clock that jumps back adds no waiting time", function()
	local profile = withMuseum({ wait = 100, last = NOW })
	Treasures.record(profile, SWING, NOW + 86400, never)
	equal(profile.treasures.wait, 100 + Treasures.MAX_STEP)
	Treasures.record(profile, SWING, NOW, never)
	equal(profile.treasures.wait, 100 + Treasures.MAX_STEP)
	equal(profile.treasures.last, NOW)
end)

test("many swings in the same second are not extra rolls", function()
	local profile = withMuseum({ wait = 300, last = NOW })
	for _ = 1, 50 do
		equal(Treasures.record(profile, SWING, NOW, always), nil)
	end
	equal(profile.treasures.wait, 300)
end)

test("a missing random waits, and a random of 1 still picks a real piece", function()
	local profile = withMuseum({ wait = Treasures.PITY, last = NOW })
	equal(Treasures.record(profile, SWING, NOW + 1), nil)
	local rolls = { 0, 1 }
	local result = Treasures.record(profile, SWING, NOW + 1, function()
		return table.remove(rolls, 1) :: number
	end) :: any
	equal(result.id, "GlassBottle")
end)

test("a broken saved field is repaired inside record", function()
	for _, junk in TestKit.garbage do
		local profile = TestKit.profile()
		profile.treasures = junk
		Treasures.record(profile, SWING, NOW, never)
		equal(profile.treasures, { found = {}, claimed = {}, wait = Treasures.MAX_STEP, last = NOW })
	end
end)

test("a find belongs to the layer being dug, and a new one pays no coins", function()
	for _, layer in Treasures.Layers do
		local profile = withMuseum({ wait = Treasures.PITY, last = NOW }, { coins = 5 })
		local result = Treasures.record(profile, { swings = 1, depth = layer.bottom - 1 }, NOW, always) :: any
		equal(result.id, layer.pieces[1].id)
		equal({ result.layer, result.isNew, result.coins, result.setFound }, { layer.id, true, 0, 1 } :: { any })
		equal(profile.coins, 5)
	end
end)

test("a duplicate pays by layer and rebirths, and coins stop at the cap", function()
	local function again(layer: any, rebirths: number, coins: any): (any, any)
		local profile = withMuseum({ found = foundAll(), wait = Treasures.PITY, last = NOW }, { rebirths = rebirths, coins = coins })
		return Treasures.record(profile, { swings = 1, depth = layer.bottom - 1 }, NOW, always), profile
	end
	local previous = 0
	for _, layer in Treasures.Layers do
		local result, profile = again(layer, 0, 7)
		truthy(result.coins > previous, "deeper pays more")
		equal(profile.coins, 7 + result.coins)
		equal({ result.isNew, result.setDone, result.allDone, result.count }, { false, false, false, 2 } :: { any })
		previous = result.coins
	end
	local topsoil = Treasures.Layers[1]
	equal((again(topsoil, 1, 0)).coins, 380) -- 120 * 2^1.65 = 376.6
	local capped, rich = again(topsoil, 0, 1e12 - 50)
	equal({ capped.coins, rich.coins }, { 50, 1e12 })
	local _, broken = again(topsoil, 0, 0 / 0)
	equal(broken.coins, 120)
end)

test("setDone and allDone are true only on the find that finishes them", function()
	local found = foundAll({ "Topsoil" })
	found.PotteryPiece = nil
	local profile = withMuseum({ found = found, wait = Treasures.PITY, last = NOW })
	local result = Treasures.record(profile, SWING, NOW, always) :: any
	equal({ result.setDone, result.allDone, result.setFound }, { true, false, 4 } :: { any })

	found = foundAll()
	found.PotteryPiece = nil
	profile = withMuseum({ found = found, wait = Treasures.PITY, last = NOW })
	result = Treasures.record(profile, SWING, NOW, always) :: any
	equal({ result.setDone, result.allDone }, { true, true })
end)

-- Claims ------------------------------------------------------------------------

test("a finished set pays once", function()
	local game, service, player = setup(withMuseum({ found = foundAll({ "Clay" }) }, { coins = 10 }))
	truthy(service.handle(player, claimMessage("Clay")))
	equal(game.profiles[player].coins, 10 + 2250)
	truthy(service.handle(player, claimMessage("Clay")))
	equal(game.profiles[player].coins, 10 + 2250)
	equal({ game.updates, #game.toasts, #game.feedbacks }, { 1, 1, 1 })
	equal(game.feedbacks[1].payload, { kind = "treasureSet", set = "Clay", coins = 2250 })
end)

test("an unfinished set pays nothing and says so", function()
	local found = foundAll({ "Clay" })
	found.ClaySeal = nil
	local game, service, player = setup(withMuseum({ found = found }))
	truthy(service.handle(player, claimMessage("Clay")))
	truthy(service.handle(player, claimMessage(Treasures.ALL)))
	equal({ game.updates, game.profiles[player].coins, #game.toasts }, { 0, 0, 2 })
end)

test("hostile payloads are absorbed without an update", function()
	local game, service, player = setup(withMuseum({ found = foundAll() }))
	for _, junk in TestKit.garbage do
		falsy(service.handle(player, junk))
		truthy(service.handle(player, claimMessage(junk)))
	end
	truthy(service.handle(player, claimMessage(nil)))
	truthy(service.handle(player, claimMessage("clay")))
	falsy(service.handle(player, { kind = "claimQuest", set = "Clay" }))
	equal({ game.updates, game.profiles[player].coins, #game.toasts }, { 0, 0, 0 })
end)

test("a missing profile is safe", function()
	local game, service = setup(TestKit.profile())
	local stranger = { Name = "Early" }
	truthy(service.handle(stranger, claimMessage("Clay")))
	equal({ game.updates, #game.toasts, #game.feedbacks }, { 0, 0, 0 })
end)

test("the claim is checked again on the draft, which may be newer than the read", function()
	local game = TestKit.game()
	local deps = game.deps(Treasures)
	local player = game.player("Digger", withMuseum({ found = foundAll(), claimed = { Clay = true, All = true } }))
	local grants = 0
	deps.grantTitle = function()
		grants += 1
	end
	deps.read = function(): any
		return withMuseum({ found = foundAll() })
	end
	local service = TreasuresService.new(deps)
	service.handle(player, claimMessage("Clay"))
	service.handle(player, claimMessage("All"))
	equal({ game.updates, game.profiles[player].coins, grants, #game.toasts }, { 2, 0, 0, 0 })
end)

test("the full museum pays once and grants the title on the same draft", function()
	local titles = {}
	local game, service, player = setup(withMuseum({ found = foundAll() }), function(draft: any, id: string)
		draft.granted = id
		table.insert(titles, id)
	end)
	service.handle(player, claimMessage("Stone"))
	equal(titles, {})
	service.handle(player, claimMessage("All"))
	service.handle(player, claimMessage("All"))
	equal(titles, { "Archaeologist" })
	equal(game.profiles[player].granted, "Archaeologist")
	equal(game.profiles[player].coins, 4800 + 150000)
end)

test("the full museum works without grantTitle, and a failing grantTitle loses nothing", function()
	local game, service, player = setup(withMuseum({ found = foundAll() }))
	service.handle(player, claimMessage("All"))
	equal(game.profiles[player].coins, 150000)

	game, service, player = setup(withMuseum({ found = foundAll() }), function()
		error("titles are down")
	end)
	falsy(pcall(service.handle, player, claimMessage("All")))
	equal(game.profiles[player].coins, 0)
	equal(Treasures.view(game.profiles[player]).ready[7], "All")
end)

-- Showing -----------------------------------------------------------------------

test("announce sends the find and ignores anything else", function()
	local game, service, player = setup(TestKit.profile())
	service.announce(player, nil)
	for _, junk in TestKit.garbage do
		service.announce(player, junk)
	end
	equal({ #game.toasts, #game.feedbacks }, { 0, 0 })

	local profile = withMuseum({ wait = Treasures.PITY, last = NOW })
	service.announce(player, Treasures.record(profile, SWING, NOW, always))
	local payload = game.feedbacks[1].payload
	equal({ payload.kind, payload.id, payload.isNew, payload.setFound, payload.setTotal }, { "treasure", "PotteryPiece", true, 1, 4 } :: { any })
	truthy(#payload.fact > 0)
	equal(#game.toasts, 1)
end)

test("view lists what is ready and survives garbage", function()
	local view = Treasures.view(withMuseum({ found = foundAll({ "Topsoil", "Clay" }), claimed = { Clay = true } }))
	equal({ view.count, view.total }, { 8, 24 })
	equal(view.ready, { "Topsoil" })
	equal(#Treasures.view(withMuseum({ found = foundAll() })).ready, 7)
	for _, junk in TestKit.garbage do
		equal(Treasures.view({ treasures = junk }).count, 0)
	end
	equal(Treasures.view(nil).count, 0)
end)

-- Simulation ---------------------------------------------------------------------
-- Digging time only. The clock is whole seconds, like os.time().

local HOUR = 3600

local function random(): number
	return math.random()
end

local function dig(profile: any, depth: number, secondsPerSwing: number, clock: number, stop: (number) -> boolean, onFind: ((any, number) -> ())?): number
	local facts = { swings = 1, depth = depth }
	local start = clock
	while not stop(clock - start) do
		clock += secondsPerSwing
		local result = Treasures.record(profile, facts, math.floor(clock), random)
		if result and onFind then
			onFind(result, clock - start)
		end
	end
	return clock
end

local function finishLayer(profile: any, layer: any, secondsPerSwing: number, clock: number): number
	local done = false
	return dig(profile, layer.bottom - 1, secondsPerSwing, clock, function()
		return done
	end, function(result)
		done = done or result.setDone
	end)
end

local function percentile(sorted: { number }, share: number): number
	return sorted[math.max(1, math.ceil(#sorted * share))]
end

local function average(list: { number }): number
	local sum = 0
	for _, value in list do
		sum += value
	end
	return sum / #list
end

test("every way of digging finds things at the same rate", function()
	math.randomseed(1)
	local ways = { { "Hands", 0.62 }, { "Iron Shovel", 0.34 }, { "Core Drill", 0.14 }, { "Slow Auto Dig", 1.5 } } :: { { any } }
	for _, way in ways do
		local gaps: { number } = {}
		local last = 0
		dig(withMuseum({ last = NOW }), 10, way[2], NOW, function(elapsed)
			return elapsed >= 100 * HOUR
		end, function(_, elapsed)
			table.insert(gaps, elapsed - last)
			last = elapsed
		end)
		table.sort(gaps)
		local mean = average(gaps)
		print(string.format("SIM find gap, %s (%.2f s a swing), 100 h: mean %.1f min, shortest %.1f, longest %.1f, %d finds",
			way[1], way[2], mean / 60, gaps[1] / 60, gaps[#gaps] / 60, #gaps))
		truthy(mean > 4.5 * 60 and mean < 6.5 * 60, "mean gap")
		truthy(gaps[1] >= Treasures.MIN_GAP - 2, "shortest gap")
		truthy(gaps[#gaps] <= Treasures.PITY + 2, "longest gap")
	end
end)

test("time to complete a layer", function()
	math.randomseed(2)
	for _, layer in Treasures.Layers do
		local times: { number } = {}
		for _ = 1, 300 do
			table.insert(times, finishLayer(withMuseum({ last = NOW }), layer, 1, NOW) - NOW)
		end
		table.sort(times)
		print(string.format("SIM complete %s, 300 players: mean %.0f min, median %.0f, 9 in 10 within %.0f",
			layer.name, average(times) / 60, percentile(times, 0.5) / 60, percentile(times, 0.9) / 60))
		truthy(average(times) > 20 * 60 and average(times) < 60 * 60, "mean time")
	end
end)

test("time to complete the museum", function()
	math.randomseed(3)
	local times: { number } = {}
	for _ = 1, 100 do
		local profile = withMuseum({ last = NOW })
		local clock = NOW
		for _, layer in Treasures.Layers do
			clock = finishLayer(profile, layer, 1, clock)
		end
		equal(Treasures.view(profile).count, 24)
		table.insert(times, clock - NOW)
	end
	table.sort(times)
	print(string.format("SIM complete all six, 100 players: mean %.1f h, 9 in 10 within %.1f h", average(times) / HOUR, percentile(times, 0.9) / HOUR))
end)

test("duplicates are a small extra and the topsoil is the worst place to farm them", function()
	math.randomseed(4)
	-- rebirths and the sell multiplier (1 + 0.5r) times the best world open at that point
	local stages = { { 0, 1 }, { 1, 1.5 * 1.6 }, { 3, 2.5 * 2.4 }, { 6, 4 * 3.5 }, { 10, 6 * 3.5 } }
	local worst = 0
	for _, stage in stages do
		local previous = 0
		for _, layer in Treasures.Layers do
			local profile = withMuseum({ found = foundAll(), last = NOW }, { rebirths = stage[1] })
			dig(profile, layer.bottom - 1, 1, NOW, function(elapsed)
				return elapsed >= 40 * HOUR
			end)
			local perHour = profile.coins / 40
			truthy(perHour > previous, "deeper earns more")
			previous = perHour
			-- Bare hands: 1 unit every 0.62 s. Every other tool mines more, so this is the highest share.
			local mined = HOUR / 0.62 * layer.value * stage[2]
			worst = math.max(worst, perHour / mined)
			if stage[1] == 0 then
				print(string.format("SIM duplicates in %s at 0 rebirths: %.0f coins an hour, %.1f%% of mining with bare hands", layer.name, perHour, 100 * perHour / mined))
			end
		end
	end
	print(string.format("SIM highest share of bare-hands mining at 0 to 10 rebirths: %.1f%%", 100 * worst))
	truthy(worst < 0.1, "duplicates stay small")
end)

TestKit.finish("Treasures")
