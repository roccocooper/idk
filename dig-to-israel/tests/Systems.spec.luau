--!strict
-- All eight systems together, driven the way the game would drive them.
local TestKit = require("./support/testkit")
local Systems = require("../src/server/Systems")
local PARTS: any = {
	Achievements = { rules = require("../src/shared/Achievements"), service = require("../src/server/AchievementsService") },
	Collection = { rules = require("../src/shared/Collection"), service = require("../src/server/CollectionIndexService") },
	Treasures = { rules = require("../src/shared/Treasures"), service = require("../src/server/TreasuresService") },
	SeasonalEvents = { rules = require("../src/shared/SeasonalEvents"), service = require("../src/server/SeasonalEventsService") },
	Titles = { rules = require("../src/shared/Titles"), service = require("../src/server/TitlesService") },
	Leaderboards = { rules = require("../src/shared/Leaderboards"), service = require("../src/server/LeaderboardsService") },
	Tutorial = { rules = require("../src/shared/Tutorial"), service = require("../src/server/TutorialService") },
	Trading = { rules = require("../src/shared/Trading"), service = require("../src/server/TradingService") },
}
local FIELDS = { "achievements", "collection", "treasures", "season", "titles", "ranks", "tutorial", "trades" }

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local VALUES = { Dirt = 8, Clay = 15, Stone = 32, DeepRock = 64, Magma = 140, Israel = 320 }
local LAYERS = { { 32, "Dirt" }, { 200, "Clay" }, { 440, "Stone" }, { 720, "DeepRock" }, { 1040, "Magma" }, { 1320, "Israel" } }

-- Length of the value as JSON. Errors on anything a DataStore or a remote would refuse or change.
local function jsonSize(value: any, path: string): number
	if type(value) == "number" then
		assert(value == value and math.abs(value) ~= math.huge, path .. " is not finite")
		return #string.format("%.14g", value)
	elseif type(value) == "string" then
		return #value + 2
	elseif type(value) == "boolean" then
		return 5
	end
	assert(type(value) == "table", `{path} is a {type(value)}`)
	local count, size = 0, 2
	for key, item in value do
		count += 1
		assert(type(key) == "string" or #value > 0, `{path} has a key that would be lost`)
		size += jsonSize(item, `{path}.{key}`) + 1 + (if type(key) == "string" then #key + 3 else 0)
	end
	assert(#value == 0 or #value == count, `{path} mixes a list with named keys`)
	return size
end

local function newWorld(parts: any?): any
	local game = TestKit.game()
	local world: any = { game = game, board = {}, titles = {} }
	local deps = game.deps(nil)
	deps.rules = nil
	deps.live = true
	deps.canSubmit = function()
		return true
	end
	deps.canTrade = deps.canSubmit
	deps.present = function(player: any, display: any)
		world.titles[player] = display
	end
	deps.board = {
		submit = function(key: string, userId: number, value: number): boolean
			world.board[`{key}/{userId}`] = value
			return true
		end,
		top = function(): any
			return {}
		end,
	}
	local seed = 7
	deps.random = function(): number
		seed = (seed * 16807) % 2147483647
		return seed / 2147483647
	end
	world.deps = deps
	world.hub = Systems.new(deps, parts or PARTS)

	-- What the game's own code would do around the hub.
	function world.enter(name: string, profile: any): any
		local player = game.player(name, world.hub.sanitize(profile))
		world.hub.join(player)
		return player
	end
	function world.change(player: any, mutator: (any) -> any)
		local results
		deps.update(player, function(draft: any)
			results = world.hub.record(draft, mutator(draft))
		end)
		world.hub.announce(player, results)
	end
	function world.swing(player: any, depth: number, vein: string?)
		game.clock += 1
		world.change(player, function(draft: any): any
			local layer = "Dirt"
			for _, entry in LAYERS do
				if depth >= entry[1] :: number then
					layer = entry[2] :: string
				end
			end
			draft.resources[layer] = (draft.resources[layer] or 0) + 2
			draft.bestDepth = math.max(draft.bestDepth, depth)
			draft.sawIsrael = draft.sawIsrael or layer == "Israel"
			return { swings = 1, resources = { [layer] = 2 }, depth = depth, vein = vein }
		end)
	end
	function world.sell(player: any)
		world.change(player, function(draft: any): any
			local coins, count = 0, 0
			for name, amount in draft.resources do
				coins += amount * (VALUES :: any)[name]
				count += amount
			end
			draft.resources = {}
			draft.coins = math.min(draft.coins + coins, 1e12)
			return { sellCoins = coins, sellItems = count, sellFill = 1 }
		end)
	end
	function world.send(player: any, payload: any)
		truthy(world.hub.handle(player, payload), payload.kind)
	end
	return world
end

test("a whole journey: first dig to Israel, claims, a trade and a second visit", function()
	local world = newWorld()
	local game, hub = world.game, world.hub
	local ana = world.enter("Ana", TestKit.profile())
	for _, field in FIELDS do
		truthy(type(game.profiles[ana][field]) == "table", field)
	end
	equal(world.titles[ana], nil, "no title until one is worn")

	-- The guide: fill the bag, sell it, buy the shovel.
	for _ = 1, 30 do
		world.swing(ana, 5)
	end
	world.sell(ana)
	truthy(game.profiles[ana].coins >= 200)
	world.change(ana, function(draft: any): any
		draft.coins -= 200
		draft.pickaxe = "WoodShovel"
		return { boughtTool = "WoodShovel" }
	end)
	equal(hub.view(game.profiles[ana]).tutorial.mode, "off", "the guide is finished")

	-- All the way down, with everything else on the way.
	for step = 1, 3000 do
		world.swing(ana, step / 3000 * 1590, if step % 100 == 0 then "Iron" else nil)
		if step % 50 == 0 then
			world.sell(ana)
		end
	end
	world.change(ana, function(draft: any): any
		draft.items["pet:Dove:Common"] = 2
		return { items = { ["pet:Dove:Common"] = 2 }, hatched = 2 }
	end)
	world.change(ana, function(draft: any): any
		draft.rebirths += 1
		return { rebirthed = true }
	end)
	local profile = game.profiles[ana]
	truthy(profile.titles.owned.JourneyComplete and profile.titles.owned.Reborn)
	equal(profile.ranks.weekRebirths, 1)
	truthy(next(profile.treasures.found), "50 minutes of digging find something")

	-- Every waiting achievement pays exactly once.
	for _ = 1, 2 do
		local before = game.profiles[ana].coins
		for _, track in PARTS.Achievements.rules.TRACKS do
			for tier in track.tiers do
				game.clock += 5
				world.send(ana, { kind = "claimAchievement", track = track.id, tier = tier })
			end
		end
		world.gained = game.profiles[ana].coins - before
	end
	equal(world.gained, 0)
	truthy(game.profiles[ana].titles.owned.DeepDigger, "the depth track hands out its title")
	world.send(ana, { kind = "equipTitle", title = "DeepDigger" })
	equal(world.titles[ana].text, "Deep Digger")

	-- A trade puts the new pet in the other player's collection book.
	local ben = world.enter("Benny", TestKit.profile())
	local function last(player: any): any
		for index = #game.feedbacks, 1, -1 do
			local entry = game.feedbacks[index]
			if entry.player == player and entry.payload.trade then
				return entry.payload.trade
			end
		end
		return nil
	end
	local function trade(player: any, op: string, items: any?)
		local seen = last(player)
		world.send(player, { kind = "trade", op = op, id = seen.id, rev = seen.rev, items = items })
	end
	world.send(ana, { kind = "trade", op = "request", target = ben.UserId })
	trade(ben, "accept")
	trade(ana, "offer", { ["pet:Dove:Common"] = 1 })
	game.clock += 10
	trade(ana, "lock")
	trade(ben, "lock")
	trade(ana, "confirm")
	local bookBefore = TestKit.copy(game.profiles[ben].collection)
	trade(ben, "confirm")
	equal(game.profiles[ben].items, { ["pet:Dove:Common"] = 1 })
	falsy(pcall(equal, game.profiles[ben].collection, bookBefore), "the Dove is in the book")

	-- Leave and come back: nothing is lost, repeated or announced again.
	hub.tick()
	hub.leave(ana)
	truthy(world.board[`live_rebirths/{ana.UserId}`] == 1, "the last score is sent on leave")
	local saved = TestKit.copy(game.profiles[ana])
	local toasts = #game.toasts
	local again = world.enter("Ana", TestKit.copy(saved))
	for index = toasts + 1, #game.toasts do
		falsy(string.find(game.toasts[index].text, "coins", 1, true), game.toasts[index].text)
	end
	equal(game.profiles[again].coins, saved.coins)
	for _, field in FIELDS do
		equal(game.profiles[again][field], saved[field], field)
	end
end)

test("everything saved and sent survives a DataStore and a remote, and stays small", function()
	local world = newWorld()
	local profile = TestKit.profile({ rebirths = 999, bestDepth = 1600, sawIsrael = true })
	local player = world.enter("Max", profile)
	for step = 1, 40000 do
		world.game.clock += 37
		world.change(player, function(draft: any): any
			return {
				swings = 1, resources = { Dirt = 9, Clay = 9, Stone = 9, DeepRock = 9, Magma = 9, Israel = 9 },
				depth = step % 1600, vein = "Israel Crystal", sellCoins = 9e8, sellFill = 1, hatched = 1, merged = 1,
				crates = 1, quests = 1, chests = 1,
			}
		end)
	end
	local saved, sent = 0, 0
	for _, field in FIELDS do
		saved += jsonSize(world.game.profiles[player][field], field)
	end
	sent = jsonSize(world.hub.view(world.game.profiles[player]), "view")
	for _, entry in world.game.feedbacks do
		jsonSize(entry.payload, "feedback")
	end
	print(`     a very full profile adds {saved} bytes to the save and {sent} to each State snapshot`)
	truthy(saved < 10000 and sent < 10000)
end)

test("sanitize repairs any garbage in any field and keeps an old profile's proof", function()
	local world = newWorld()
	for _, junk in TestKit.garbage do
		local profile = TestKit.profile({ coins = 50 })
		for _, field in FIELDS do
			profile[field] = junk
		end
		world.hub.sanitize(profile)
		local once = TestKit.copy(profile)
		equal(world.hub.sanitize(profile), once, "a second pass changes nothing")
		equal(profile.coins, 50)
		jsonSize(profile, "profile")
	end
	-- A player from before this update.
	local world2 = newWorld()
	local old = world2.enter("Old", TestKit.profile({ rebirths = 3, bestDepth = 900, pickaxe = "IronShovel" }))
	local profile = world2.game.profiles[old]
	truthy(profile.titles.owned.ThriceReborn and profile.titles.owned.StoneBreaker)
	equal(world2.hub.view(profile).tutorial.mode, "off", "no beginner guide for them")
end)

test("a broken system stops neither the game's update nor the other systems", function()
	local parts = table.clone(PARTS)
	local broken = table.clone(PARTS.Collection.rules)
	broken.record = function()
		error("oops")
	end
	parts.Collection = { rules = broken, service = PARTS.Collection.service }
	local world = newWorld(parts)
	local player = world.enter("Ana", TestKit.profile())
	for _ = 1, 60 do
		world.swing(player, 250)
	end
	equal(world.game.profiles[player].resources.Clay, 120)
	truthy(world.game.profiles[player].titles.owned.ClayBreaker)
end)

test("titles earned while Titles was off arrive on the next join", function()
	local parts = table.clone(PARTS)
	parts.Titles = nil
	local world = newWorld(parts)
	local player = world.enter("Ana", TestKit.profile({ treasures = { claimed = { All = true } } }))
	local later = newWorld()
	local again = later.enter("Ana", TestKit.copy(world.game.profiles[player]))
	truthy(later.game.profiles[again].titles.owned.Archaeologist)
end)

test("systems can be switched on one at a time", function()
	for name, part in PARTS do
		local world = newWorld({ [name] = part })
		local player = world.enter("Solo", TestKit.profile())
		for _ = 1, 20 do
			world.swing(player, 300, "Iron")
		end
		world.sell(player)
		world.hub.view(world.game.profiles[player])
		world.hub.tick()
		world.hub.leave(player)
		local present = 0
		for _, field in FIELDS do
			present += if world.game.profiles[player][field] ~= nil then 1 else 0
		end
		equal(present, 1, name)
	end
	local world = newWorld()
	world.deps.board = nil
	equal(Systems.new(world.deps, PARTS).service("Leaderboards"), nil, "no adapter, no leaderboards")
end)

test("the Action route: other kinds are left alone, garbage never errors or changes anything", function()
	local world = newWorld()
	local player = world.enter("Ana", TestKit.profile({ coins = 10 }))
	for _, kind in { "sell", "buyTool", "claimQuest", "", "trades" } do
		falsy(world.hub.handle(player, { kind = kind }))
	end
	local before = TestKit.copy(world.game.profiles[player])
	local kinds = {
		"claimAchievement", "equipTitle", "claimCollectionPage", "claimTreasureSet", "claimEventStep", "trade",
	}
	for _, junk in TestKit.garbage do
		falsy(world.hub.handle(player, junk))
		for _, kind in kinds do
			world.send(player, {
				kind = kind, track = junk, tier = junk, title = junk, page = junk, set = junk, step = junk, op = junk,
				id = junk, rev = junk, items = junk, target = junk,
			})
		end
		-- A player whose profile never loaded.
		world.hub.handle({ Name = "Ghost", UserId = 1 }, { kind = "claimEventStep", step = junk })
	end
	equal(world.game.profiles[player], before)
end)

test("the cost of one dig", function()
	local world = newWorld()
	local player = world.enter("Ana", TestKit.profile())
	for step = 1, 2000 do
		world.swing(player, step % 1600, "Iron")
	end
	local draft = TestKit.copy(world.game.profiles[player])
	local facts = { swings = 1, resources = { Clay = 2 }, depth = 300 }
	local rounds = 50000
	local start = os.clock()
	for _ = 1, rounds do
		world.hub.record(draft, facts)
	end
	local each = (os.clock() - start) / rounds * 1e6
	print(`     all systems together: {string.format("%.1f", each)} microseconds a dig`)
	truthy(each < 200)
end)

TestKit.finish("Systems")
