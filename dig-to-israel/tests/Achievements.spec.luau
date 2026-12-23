--!strict
local TestKit = require("./support/testkit")
local Achievements = require("../src/shared/Achievements")
local AchievementsService = require("../src/server/AchievementsService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local NOW = 1_800_000_000
local FIELD = Achievements.FIELD

local function fresh(overrides: { [string]: any }?): any
	local profile = TestKit.profile(overrides)
	profile[FIELD] = Achievements.default()
	return profile
end

local function record(profile: any, facts: any): { any }
	local result = Achievements.record(profile, facts, NOW)
	return if result then result.reached else {}
end

local function setup(profile: any, grantTitle: any?)
	local game = TestKit.game()
	local deps = game.deps(Achievements)
	deps.grantTitle = grantTitle
	return game, game.player("Digger", profile), AchievementsService.new(deps), deps
end

local function claimOf(track: any, tier: any): any
	return { kind = "claimAchievement", track = track, tier = tier }
end

-- Data ------------------------------------------------------------------------

test("track data is well formed", function()
	local ids, titles = {}, {}
	for _, track in Achievements.TRACKS do
		falsy(ids[track.id], track.id)
		ids[track.id] = true
		truthy(#track.tiers <= 20, "tier count")
		local last = { goal = 0, coins = 0 }
		for _, tier in track.tiers do
			truthy(tier.goal > last.goal and tier.coins > last.coins, `{track.id} rises`)
			last = tier
		end
		if track.title then
			table.insert(titles, track.title)
		end
	end
	table.sort(titles)
	equal(titles, { "CrateCracker", "DeepDigger", "MarketMaster", "MergeMaster", "PetFriend", "QuestHero", "TonOfDirt", "VeinHunter" })
end)

-- Recording -------------------------------------------------------------------

test("each fact feeds its own tracks", function()
	local profile = fresh()
	record(profile, {
		resources = { Dirt = 3, Israel = 2 }, depth = 60.9, vein = "Diamond", sellCoins = 40,
		hatched = 2, merged = 3, crates = 4, quests = 1, chests = 5,
	})
	local got = {}
	for id, progress in profile[FIELD].tracks do
		got[id] = progress.n
	end
	equal(got, { materials = 5, israel = 2, depth = 60, veins = 1, gems = 1, sales = 40, hatches = 2, merges = 3, crates = 4, quests = 1, chests = 5 })
end)

test("a common vein is not a gem", function()
	local profile = fresh()
	record(profile, { vein = "Coal" })
	equal(profile[FIELD].tracks.gems, nil)
end)

test("sums add up and bests keep the best", function()
	local profile = fresh()
	record(profile, { resources = { Dirt = 60 }, depth = 90 })
	record(profile, { resources = { Dirt = 39 }, depth = 20 })
	equal(profile[FIELD].tracks.materials.n, 99)
	equal(profile[FIELD].tracks.depth.n, 90)
end)

test("a tier is reported exactly at its goal and only once", function()
	local profile = fresh()
	equal(Achievements.record(profile, { resources = { Dirt = 99 } }, NOW), nil)
	equal(record(profile, { resources = { Dirt = 1 } }), { { track = "materials", tier = 1, name = "Ton of Dirt", coins = 100 } })
	equal(Achievements.record(profile, { resources = { Dirt = 1 } }, NOW), nil)
end)

test("one jump can reach several tiers", function()
	equal(#record(fresh(), { depth = 440 }), 3)
end)

test("a lifetime best survives the game resetting bestDepth", function()
	local profile = fresh({ bestDepth = 500 })
	record(profile, { depth = 500 })
	profile.bestDepth = 0
	record(profile, { depth = 4 })
	equal(profile[FIELD].tracks.depth.n, 500)
end)

test("a rebirth is counted from the profile", function()
	local profile = fresh({ rebirths = 1 })
	local reached = record(profile, { rebirthed = true })
	equal(#reached, 1)
	equal(reached[1].track, "rebirths")
	equal(reached[1].coins, Achievements.reward(Achievements.find("rebirths") :: any, 1, 1))
end)

test("garbage facts never throw or change a counter", function()
	for _, junk in TestKit.garbage do
		local profile = fresh()
		record(profile, junk)
		equal(profile[FIELD], Achievements.default())
	end
	for _, junk in { -5, 0 / 0, math.huge, -math.huge, "9", {}, true, 0.5 } :: { any } do
		local profile = fresh()
		record(profile, {
			resources = { Dirt = junk }, depth = junk, sellCoins = junk, hatched = junk, merged = junk,
			crates = junk, quests = junk, chests = junk, vein = if type(junk) == "string" then nil else junk,
		})
		equal(profile[FIELD], Achievements.default())
	end
end)

test("counters stay whole, finite and exact at the ceiling", function()
	local profile = fresh()
	profile[FIELD].tracks.sales = { n = 1e15 - 3, at = { -1, -1, -1, -1, -1, -1 } }
	record(profile, { sellCoins = 1 })
	equal(profile[FIELD].tracks.sales.n, 1e15 - 2)
	record(profile, { sellCoins = 1e12 })
	record(profile, { sellCoins = 1e300 })
	equal(profile[FIELD].tracks.sales.n, 1e15)
	truthy((1e15 - 1) + 1 == 1e15 and 1e15 - 1 ~= 1e15, "exact")
end)

-- Old saves -------------------------------------------------------------------

test("an old save starts with proven tiers done and nothing to claim", function()
	local profile = TestKit.profile({ rebirths = 6, bestDepth = 1400, sawIsrael = true, resources = { Dirt = 900 }, coins = 5 })
	equal(Achievements.record(profile, {}, NOW), nil)
	local view = Achievements.view(profile)
	equal(view.ready, 0)
	equal(view.tracks, {
		rebirths = { n = 6, tiers = { 0, 0, 0 } },
		depth = { n = 1400, tiers = { 0, 0, 0, 0, 0, 0 } },
		israel = { n = 1, tiers = { 0 } },
	})
	equal(#record(profile, { depth = 1550 }), 1, "the next tier still counts")
end)

test("seeding ignores garbage profile fields", function()
	for _, junk in TestKit.garbage do
		local state = Achievements.sanitize(nil, { rebirths = junk, bestDepth = junk, sawIsrael = if junk == true then 1 else junk })
		for id, progress in state.tracks do
			truthy(progress.n >= 1 and progress.n < math.huge and progress.n % 1 == 0, id)
		end
	end
end)

-- Sanitize --------------------------------------------------------------------

test("sanitize survives garbage at every level", function()
	for _, junk in TestKit.garbage do
		equal(Achievements.sanitize(junk), Achievements.default())
		equal(Achievements.sanitize({ tracks = junk }), Achievements.default())
		equal(Achievements.sanitize({ tracks = { depth = junk } }), Achievements.default())
		local state = Achievements.sanitize({ tracks = { depth = { n = junk, at = { junk } }, nope = { n = 5, at = {} } } })
		equal(state.tracks.nope, nil)
		equal(Achievements.sanitize(state), state, "stable")
		Achievements.view({ [FIELD] = state })
	end
end)

test("a damaged number is rebuilt from the tiers that were reached", function()
	local state = Achievements.sanitize({ tracks = { depth = { n = 0 / 0, at = { -1, 2 } } } })
	equal(state.tracks.depth, { n = 200, at = { -1, 2 } })
end)

test("a damaged paid list never pays twice", function()
	for _, at in { "x", { "x", "x" } } :: { any } do
		local profile = fresh()
		profile[FIELD] = { tracks = { depth = { n = 210, at = at } } }
		equal(record(profile, {}), {})
		equal(Achievements.view(profile).ready, 0)
		equal(profile[FIELD].tracks.depth.n, 210)
	end
end)

test("a paid tier this server does not know about stays paid", function()
	local at = table.create(9, -1)
	equal(Achievements.sanitize({ tracks = { depth = { n = 1600, at = at } } }).tracks.depth.at, at)
	equal(#Achievements.view({ [FIELD] = { tracks = { depth = { n = 1600, at = at } } } }).tracks.depth.tiers, 7)
end)

test("a tier added by a game update opens for players already past it", function()
	local track = Achievements.find("chests") :: any
	local profile = fresh()
	profile[FIELD].tracks.chests = { n = 400, at = { -1, -1, -1, -1, -1 } }
	table.insert(track.tiers, { goal = 300, coins = 90_000 })
	local ok, reached = pcall(record, profile, {})
	table.remove(track.tiers)
	truthy(ok)
	equal(#reached, 1)
	equal(reached[1].tier, 6)
end)

-- Claiming --------------------------------------------------------------------

test("a claim pays once", function()
	local profile = fresh()
	record(profile, { depth = 100 })
	local game, player, service = setup(profile)
	truthy(service.handle(player, claimOf("depth", 1)))
	truthy(service.handle(player, claimOf("depth", 1)))
	equal(game.profiles[player].coins, 50)
	equal(#game.toasts, 1)
	equal(#game.feedbacks, 1)
	equal(Achievements.view(game.profiles[player]).ready, 0)
end)

test("waiting for more rebirths does not raise the coins", function()
	local profile = fresh()
	record(profile, { depth = 440 })
	profile.rebirths = 50
	record(profile, { rebirthed = true })
	equal(Achievements.view(profile).tracks.depth.tiers, { 50, 150, 600 })
	equal((Achievements.claim(profile, "depth", 3) :: any).coins, 600)
end)

test("rebirth scaling uses the count when the tier was reached", function()
	local profile = fresh({ rebirths = 3 })
	record(profile, { depth = 200 })
	equal(Achievements.view(profile).tracks.depth.tiers, { 490, 1480 }) -- 4^1.65 = 9.849
end)

test("tiers can be claimed in any order", function()
	local profile = fresh()
	record(profile, { depth = 440 })
	truthy(Achievements.claim(profile, "depth", 3))
	truthy(Achievements.claim(profile, "depth", 1))
	falsy(Achievements.claim(profile, "depth", 3))
	equal(Achievements.view(profile).tracks.depth.tiers, { 0, 150, 0 })
end)

test("bad claims pay nothing and make no update", function()
	local profile = fresh()
	record(profile, { depth = 100 })
	local game, player, service = setup(profile)
	for _, junk in TestKit.garbage do
		truthy(service.handle(player, claimOf(junk, 1)))
		if junk ~= 1 then
			truthy(service.handle(player, claimOf("depth", junk)))
		end
		falsy(service.handle(player, junk), "not ours")
	end
	for _, tier in { 2, 7, 8, 1.0001 } do
		service.handle(player, claimOf("depth", tier))
	end
	falsy(service.handle(player, { kind = "equipTitle" }))
	equal(game.updates, 0)
	equal(game.profiles[player].coins, 0)
end)

test("the update decides, not the earlier read", function()
	local profile = fresh()
	record(profile, { depth = 100 })
	local game, player, _, deps = setup(profile)
	local stale = TestKit.copy(profile)
	deps.read = function(): any
		return stale
	end
	local service = AchievementsService.new(deps)
	service.handle(player, claimOf("depth", 1))
	service.handle(player, claimOf("depth", 1))
	equal(game.profiles[player].coins, 50)
	equal(#game.toasts, 1)
end)

test("a player with no profile is handled quietly", function()
	local game, player, service = setup(nil)
	service.join(player)
	truthy(service.handle(player, claimOf("depth", 1)))
	equal(#game.toasts + #game.feedbacks + game.updates, 0)
end)

test("coins stop at the cap and recover from a broken balance", function()
	for _, case in { { 1e12 - 10, 1e12 }, { 0 / 0, 50 }, { -5, 50 } } do
		local profile = fresh({ coins = case[1] })
		record(profile, { depth = 100 })
		Achievements.claim(profile, "depth", 1)
		equal(profile.coins, case[2])
	end
	truthy(Achievements.reward(Achievements.find("sales") :: any, 6, 1e9) == 1e12)
end)

-- Titles ----------------------------------------------------------------------

test("only the final tier grants the title, inside the same update", function()
	local profile = fresh()
	record(profile, { depth = 1600 })
	local granted: { string } = {}
	local game, player, service = setup(profile, function(draft: any, id: string)
		draft.testTitle = id
		table.insert(granted, id)
	end)
	service.handle(player, claimOf("depth", 6))
	equal(granted, {})
	service.handle(player, claimOf("depth", 7))
	service.handle(player, claimOf("depth", 7))
	equal(granted, { "DeepDigger" })
	equal(game.profiles[player].testTitle, "DeepDigger")
end)

test("a claim works without the title system, and joining later catches up", function()
	local profile = fresh()
	record(profile, { depth = 1600 })
	local game, player, service, deps = setup(profile)
	service.handle(player, claimOf("depth", 7))
	equal(game.profiles[player].coins, 50_000)
	local granted: { string } = {}
	deps.grantTitle = function(_draft: any, id: string)
		table.insert(granted, id)
	end
	AchievementsService.new(deps).join(player)
	equal(granted, { "DeepDigger" })
end)

test("an unclaimed final tier gives no title on join", function()
	local profile = fresh()
	record(profile, { depth = 1600 })
	local granted = 0
	local _, player, service = setup(profile, function()
		granted += 1
	end)
	service.join(player)
	equal(granted, 0)
end)

-- Service ---------------------------------------------------------------------

test("a veteran joins quietly, with a title they had already earned", function()
	local granted: { string } = {}
	local game, player, service = setup(TestKit.profile({ rebirths = 12, bestDepth = 1590, coins = 7 }), function(_draft: any, id: string)
		table.insert(granted, id)
	end)
	service.join(player)
	service.join(player)
	equal(granted[1], "DeepDigger")
	equal(game.profiles[player].coins, 7)
	equal(#game.toasts + #game.feedbacks, 0)
	equal(Achievements.view(game.profiles[player]).ready, 0)
end)

test("announce sends one toast however many tiers were reached", function()
	local game, player, service = setup(fresh())
	service.announce(player, nil)
	service.announce(player, Achievements.record(fresh(), { depth = 100 }, NOW))
	service.announce(player, Achievements.record(fresh(), { depth = 1600 }, NOW))
	equal(#game.toasts, 2)
	equal(#game.feedbacks, 2)
	equal(#game.feedbacks[2].payload.reached, 7)
end)

test("view counts what is ready and changes nothing", function()
	local profile = fresh()
	record(profile, { depth = 440, vein = "Coal" })
	Achievements.claim(profile, "depth", 2)
	local before = TestKit.copy(profile)
	local view = Achievements.view(profile, NOW)
	equal(view, { ready = 3, tracks = { depth = { n = 440, tiers = { 50, 0, 600 } }, veins = { n = 1, tiers = { 100 } } } })
	equal(profile, before)
end)

TestKit.finish("Achievements")
