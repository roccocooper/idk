--!strict
local TestKit = require("./support/testkit")
local Titles = require("../src/shared/Titles")
local TitlesService = require("../src/server/TitlesService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

-- The ids shared with the sibling systems, by who hands them out.
local SOURCES: { [string]: string } = {
	Profile = "NewDigger ClayBreaker StoneBreaker CoreSeeker JourneyComplete Reborn ThriceReborn CoreRiftRunner TenTimesReborn",
	Achievements = "DeepDigger TonOfDirt MarketMaster VeinHunter PetFriend MergeMaster QuestHero CrateCracker",
	Collection = "Curator",
	Treasures = "Archaeologist",
	SeasonalEvents = "Lamplighter Merrymaker TreePlanter WayfarerOfSpring BlueAndWhite SukkahBuilder SummerDigger",
}

local function earned(overrides: any, facts: any?): { string }
	local result = Titles.record(TestKit.profile(overrides), facts)
	return if result then result.new else {}
end

local function wearing(id: string): any
	return { owned = { NewDigger = true, [id] = true }, equipped = id }
end

-- Catalogue -------------------------------------------------------------------

test("the catalogue holds exactly the shared ids, each complete", function()
	local expected, names: { [string]: boolean } = 0, {}
	for source, ids in SOURCES do
		for _, id in string.split(ids, " ") do
			expected += 1
			local title = Titles.find(id) :: any
			truthy(title, id)
			equal(title.source, source, id)
			truthy(#title.how > 0 and not string.find(title.how, "\n"), `{id} has a one-line how`)
			truthy(Titles.COLORS[title.rarity], `{id} has a known rarity`)
			-- The service compares display text, so two titles must never look the same.
			falsy(names[title.name], `{title.name} used twice`)
			names[title.name] = true
		end
	end
	equal(#Titles.CATALOGUE, expected)
end)

-- Unlocks from the profile ----------------------------------------------------

test("depth and rebirth titles unlock exactly at their threshold", function()
	equal(earned({}), { "NewDigger" })
	for _, case in {
		{ "bestDepth", 200, "ClayBreaker" }, { "bestDepth", 440, "StoneBreaker" }, { "bestDepth", 1040, "CoreSeeker" },
		{ "rebirths", 1, "Reborn" }, { "rebirths", 3, "ThriceReborn" }, { "rebirths", 6, "CoreRiftRunner" },
		{ "rebirths", 10, "TenTimesReborn" },
	} :: { any } do
		local field, at, id = case[1], case[2], case[3]
		truthy(table.find(earned({ [field] = at }), id), `{id} at {at}`)
		falsy(table.find(earned({ [field] = at - 0.01 }), id), `{id} just below {at}`)
	end
	truthy(table.find(earned({ sawIsrael = true }), "JourneyComplete"))
	falsy(table.find(earned({ bestDepth = 1600 }), "JourneyComplete"), "depth alone is not arriving")
end)

test("a veteran's first check unlocks everything at once, and only once", function()
	local draft = TestKit.profile({ bestDepth = 1600, rebirths = 12, sawIsrael = true })
	equal((Titles.record(draft, nil) :: any).new, string.split(
		"NewDigger ClayBreaker StoneBreaker CoreSeeker JourneyComplete Reborn ThriceReborn CoreRiftRunner TenTimesReborn", " "))
	equal(Titles.record(draft, nil), nil)
end)

test("the swing's depth counts before bestDepth is written", function()
	equal(earned({}, { depth = 205 }), { "NewDigger", "ClayBreaker" })
	equal(earned({ bestDepth = 450 }, { depth = 3 }), { "NewDigger", "ClayBreaker", "StoneBreaker" })
end)

test("broken numbers unlock nothing", function()
	for _, junk in { 0 / 0, math.huge, -math.huge, "500", {}, true } :: { any } do
		equal(earned({ bestDepth = junk, rebirths = junk, sawIsrael = "yes" }, { depth = junk }), { "NewDigger" })
	end
	for _, junk in TestKit.garbage do
		equal(earned({}, junk), { "NewDigger" })
		if type(junk) ~= "table" then
			equal(Titles.record(junk, nil), nil)
		end
	end
end)

test("a rebirth that lowers the stats takes no title away", function()
	local draft = TestKit.profile({ bestDepth = 1100, sawIsrael = true })
	Titles.record(draft, nil)
	truthy(Titles.equip(draft, "CoreSeeker"))
	draft.bestDepth, draft.sawIsrael, draft.rebirths = 0, false, 1
	equal((Titles.record(draft, { rebirthed = true }) :: any).new, { "Reborn" })
	draft.titles = Titles.sanitize(draft.titles, draft)
	truthy(Titles.owns(draft, "CoreSeeker") and Titles.owns(draft, "JourneyComplete"))
	equal((Titles.display(draft) :: any).text, "Core Seeker")
end)

-- grant -----------------------------------------------------------------------

test("grant takes both id forms and is true only the first time", function()
	local draft = TestKit.profile()
	truthy(Titles.grant(draft, "title:Curator"))
	falsy(Titles.grant(draft, "Curator"))
	falsy(Titles.grant(draft, "title:Curator"))
	truthy(Titles.grant(draft, "Lamplighter"))
	equal(Titles.view(draft).owned, { "Curator", "Lamplighter" })
end)

test("grant refuses unknown ids and garbage without touching the draft", function()
	local draft = TestKit.profile()
	local before = TestKit.copy(draft)
	for _, bad in { "title:", "title:title:Curator", "curator", " Curator", "Title:Curator", "owned", "__index" } do
		falsy(Titles.grant(draft, bad), bad)
	end
	falsy(Titles.grant(draft, nil))
	for _, junk in TestKit.garbage do
		equal(Titles.grant(draft, junk), false)
		if type(junk) ~= "table" then
			equal(Titles.grant(junk, "Curator"), false)
		end
	end
	equal(draft, before)
end)

test("record and grant repair a broken saved field", function()
	for _, junk in TestKit.garbage do
		for _, field in { junk, { owned = junk, equipped = junk } } :: { any } do
			local draft = TestKit.profile({ titles = TestKit.copy(field) })
			truthy(Titles.grant(draft, "Curator"))
			Titles.record(draft, nil)
			truthy(Titles.owns(draft, "Curator") and Titles.owns(draft, "NewDigger"))
		end
	end
end)

-- Saves -----------------------------------------------------------------------

test("sanitize survives garbage, and a good save comes back unchanged", function()
	equal(Titles.sanitize(nil), Titles.default())
	for _, junk in TestKit.garbage do
		equal(Titles.sanitize(junk), Titles.default())
		equal(Titles.sanitize({ owned = junk, equipped = junk }), Titles.default())
		equal(Titles.sanitize({ owned = { Curator = true }, equipped = junk }), { owned = { Curator = true } })
	end
	equal(Titles.sanitize(wearing("Curator")), wearing("Curator"))
	equal(Titles.sanitize({ owned = { Reborn = true }, equipped = "Curator" }), { owned = { Reborn = true } }, "not owned")
	equal(Titles.sanitize({ owned = { Curator = 1, Reborn = false } }), Titles.default(), "only true counts")
end)

test("an equipped id that left the catalogue shows nothing and blocks nothing", function()
	local draft = TestKit.profile({ titles = wearing("OldTitle") })
	equal(Titles.display(draft), nil)
	equal(Titles.view(draft), { owned = { "NewDigger" } })
	equal(Titles.sanitize(draft.titles), { owned = { NewDigger = true } })
	truthy(Titles.equip(draft, "NewDigger"))
	equal((Titles.display(draft) :: any).text, "New Digger")
end)

test("a retired title stays with its owners and is closed to everyone else", function()
	local clay = Titles.find("ClayBreaker") :: any
	clay.retired = true
	local ok, problem = pcall(function()
		local owner = TestKit.profile({ titles = Titles.sanitize(wearing("ClayBreaker")) })
		equal((Titles.display(owner) :: any).text, "Clay Breaker")
		truthy(Titles.equip(owner, "ClayBreaker"))
		equal(#Titles.menu(Titles.view(owner)), #Titles.CATALOGUE)
		local other = TestKit.profile({ bestDepth = 250 })
		equal((Titles.record(other, nil) :: any).new, { "NewDigger" })
		falsy(Titles.grant(other, "ClayBreaker"))
		equal(#Titles.menu(Titles.view(other)), #Titles.CATALOGUE - 1)
	end)
	clay.retired = nil
	if not ok then
		error(problem, 0)
	end
end)

-- Display and menu ------------------------------------------------------------

test("display, view and menu follow the equipped title and survive garbage", function()
	local profile = TestKit.profile({ titles = wearing("Curator") })
	equal(Titles.display(profile), { text = "Curator", rarity = "Mythical", color = Titles.COLORS.Mythical })
	for _, row in Titles.menu(Titles.view(profile)) do
		equal(row.equipped, row.id == "Curator", row.id)
		equal(row.owned, row.id == "Curator" or row.id == "NewDigger", row.id)
	end
	equal(#Titles.menu(nil), #Titles.CATALOGUE, "before the first snapshot")
	equal(Titles.display(nil), nil)
	for _, junk in TestKit.garbage do
		equal(Titles.display(junk), nil)
		equal(Titles.display({ titles = junk }), nil)
		equal(Titles.view({ titles = { owned = junk, equipped = junk } }), { owned = {} })
	end
end)

-- Cost of the dig hook --------------------------------------------------------

-- Wraps a table so every field read and write through it is counted.
local function counted(target: any, count: { reads: number, writes: number }): any
	return setmetatable({}, {
		__index = function(_, key)
			count.reads += 1
			return target[key]
		end,
		__newindex = function(_, key, value)
			count.writes += 1
			target[key] = value
		end,
	})
end

local function digCost(overrides: any): { reads: number, writes: number }
	local profile = TestKit.profile(overrides)
	Titles.record(profile, nil)
	local count = { reads = 0, writes = 0 }
	profile.titles.owned = counted(profile.titles.owned, count)
	profile.titles = counted(profile.titles, count)
	equal(Titles.record(counted(profile, count), counted({ depth = 10, swings = 1 }, count)), nil)
	return count
end

test("a dig with nothing new costs a handful of reads and no writes", function()
	local fresh, veteran = digCost({}), digCost({ bestDepth = 1600, rebirths = 50, sawIsrael = true })
	equal(fresh.writes + veteran.writes, 0)
	truthy(fresh.reads <= 10, `new player: {fresh.reads} reads`)
	truthy(veteran.reads <= 18, `veteran: {veteran.reads} reads`)
end)

test("a dig with nothing new makes no garbage", function()
	local profile = TestKit.profile({ bestDepth = 1600, rebirths = 50, sawIsrael = true })
	local facts = { depth = 1500, swings = 1 }
	Titles.record(profile, facts)
	local loops = 200_000
	local before, start = gcinfo(), os.clock()
	for _ = 1, loops do
		Titles.record(profile, facts)
	end
	local seconds, grown = os.clock() - start, gcinfo() - before
	-- One empty table per call would be about 10,000 KB. The time is printed, not asserted: this machine is shared.
	truthy(grown < 100, `{grown} KB grown`)
	print(string.format("     nothing-new check, veteran: %.2f microseconds a dig", seconds / loops * 1e6))
end)

-- Service ---------------------------------------------------------------------

local function setup(overrides: any?): (any, any, any, any)
	local game = TestKit.game()
	local deps = game.deps(Titles)
	local presented: { any } = {}
	deps.present = function(_player: any, display: any)
		table.insert(presented, if display then display.text else "none")
	end
	return game, game.player("Noa", TestKit.profile(overrides)), TitlesService.new(deps), presented
end

test("join presents once, and later only a changed title is presented", function()
	local _, player, service, presented = setup({ bestDepth = 250 })
	service.join(player)
	equal(presented, { "none" }, "join presents even without a title")
	service.join(player)
	service.handle(player, { kind = "unequipTitle" })
	equal(presented, { "none" }, "nothing changed")
	service.handle(player, { kind = "equipTitle", title = "ClayBreaker" })
	service.handle(player, { kind = "equipTitle", title = "title:ClayBreaker" })
	service.handle(player, { kind = "equipTitle", title = "Curator" })
	equal(presented, { "none", "Clay Breaker" }, "same title again, then one not owned")
	service.handle(player, { kind = "equipTitle", title = "NewDigger" })
	service.handle(player, { kind = "unequipTitle" })
	equal(presented, { "none", "Clay Breaker", "New Digger", "none" })
end)

test("a returning player's title is presented on join, and again after leaving", function()
	local _, player, service, presented = setup({ titles = wearing("Curator") })
	service.join(player)
	service.leave(player)
	service.handle(player, { kind = "unequipTitle" })
	equal(presented, { "Curator" }, "nothing is presented after leaving")
	service.join(player)
	equal(presented, { "Curator", "none" })
end)

test("a request that beats join is kept, and presented once by join", function()
	local _, player, service, presented = setup({ titles = { owned = { Curator = true } } })
	service.handle(player, { kind = "equipTitle", title = "Curator" })
	equal(presented, {})
	service.join(player)
	equal(presented, { "Curator" })
end)

test("equipping a locked title changes nothing and says how to get it", function()
	local game, player, service = setup({ titles = wearing("Reborn") })
	service.handle(player, { kind = "equipTitle", title = "Curator" })
	equal(game.profiles[player].titles, wearing("Reborn"))
	equal(#game.toasts, 1)
	truthy(string.find(game.toasts[1].text, "Claim every page", 1, true))
end)

test("equip is decided by the draft, not by an older read", function()
	local game = TestKit.game()
	local deps = game.deps(Titles)
	local player = game.player("Noa", TestKit.profile({ titles = { owned = { Curator = true } } }))
	deps.read = function()
		return TestKit.profile()
	end
	TitlesService.new(deps).handle(player, { kind = "equipTitle", title = "Curator" })
	equal(game.profiles[player].titles.equipped, "Curator")
end)

test("handle claims only its own kinds, and junk ids never reach an update", function()
	local game, player, service = setup()
	falsy(service.handle(player, nil))
	falsy(service.handle(player, { kind = "sell" }))
	for _, junk in TestKit.garbage do
		falsy(service.handle(player, junk))
		falsy(service.handle(player, { kind = junk, title = "NewDigger" }))
		truthy(service.handle(player, { kind = "equipTitle", title = junk }))
	end
	truthy(service.handle(player, { kind = "equipTitle" }))
	equal(game.updates, 0)
end)

test("join cleans a broken saved field before anything is written to it", function()
	for _, junk in TestKit.garbage do
		local game, player, service = setup({ titles = { owned = TestKit.copy(junk), equipped = junk } })
		service.join(player)
		equal(game.profiles[player].titles, { owned = { NewDigger = true } })
	end
end)

test("a player with no loaded profile is ignored", function()
	local game, _, service, presented = setup()
	local stranger = { Name = "Stranger", UserId = 1 }
	service.join(stranger)
	truthy(service.handle(stranger, { kind = "equipTitle", title = "NewDigger" }))
	truthy(service.handle(stranger, { kind = "unequipTitle" }))
	service.leave(stranger)
	equal({ #presented, #game.toasts, #game.feedbacks }, { 0, 0, 0 })
end)

test("the service works without present", function()
	local game = TestKit.game()
	local player = game.player("Noa", TestKit.profile())
	local service = TitlesService.new(game.deps(Titles))
	service.join(player)
	service.handle(player, { kind = "equipTitle", title = "NewDigger" })
	equal(game.profiles[player].titles, { owned = { NewDigger = true }, equipped = "NewDigger" })
end)

test("unlock messages: quiet for the starter, by name for one, a single toast for many", function()
	local game, player, service = setup()
	service.join(player)
	equal(#game.toasts + #game.feedbacks, 0, "a new player joins in peace")
	service.announce(player, { new = { "title:Curator" } })
	truthy(string.find(game.toasts[1].text, "Curator", 1, true))
	equal(game.feedbacks[1].payload, { kind = "titleUnlocked", titles = { "Curator" } })

	local other, veteran, second = setup({ bestDepth = 1600, rebirths = 12, sawIsrael = true })
	second.join(veteran)
	equal(#other.toasts, 1)
	truthy(string.find(other.toasts[1].text, "9 new titles", 1, true))

	second.announce(veteran, nil)
	for _, junk in TestKit.garbage do
		second.announce(veteran, junk)
		second.announce(veteran, { new = junk })
	end
	equal(#other.toasts, 1, "junk results say nothing")
end)

TestKit.finish("Titles")
