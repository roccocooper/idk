--!strict
local TestKit = require("./support/testkit")
local Collection = require("../src/shared/Collection")
local CollectionIndexService = require("../src/server/CollectionIndexService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local NOW = 1_800_000_000
local PET_EGG = { "Dove", "Olive", "Magen", "Statesman", "Lion", "Golem" }
local CLAIM = { kind = "claimCollectionPage", page = "PetEgg" }

local function bag(ids: { string }, rarity: string): { [string]: number }
	local items: { [string]: number } = {}
	for _, id in ids do
		items[`pet:{id}:{rarity}`] = 1
	end
	return items
end

local function page(profile: any, id: string): any
	for _, entry in Collection.view(profile).pages do
		if entry.id == id then
			return entry
		end
	end
	error(`no page {id}`)
end

local function entry(profile: any, id: string): any
	for _, shown in Collection.view(profile).pages do
		for _, item in shown.entries do
			if item.id == id then
				return item
			end
		end
	end
	error(`no entry {id}`)
end

local function foundCount(profile: any): number
	local total = 0
	for _, shown in Collection.view(profile).pages do
		total += shown.found
	end
	return total
end

-- Runs `body` as if a game update had put one more pet on the page.
local function withExtraPet(pageId: string, petId: string, body: () -> ())
	local target = Collection.findPage(pageId) :: any
	table.insert(target.entries, petId)
	local ok, problem = pcall(body)
	table.remove(target.entries)
	if not ok then
		error(problem, 0)
	end
end

-- Page data -------------------------------------------------------------------

test("every pet, material and vein is on exactly one page, and no page has a typo", function()
	local seen: { [string]: boolean }, pageIds: { [string]: boolean } = {}, {}
	local known = { pet = Collection.PETS, material = Collection.MATERIALS, vein = Collection.VEINS } :: any
	for _, data in Collection.PAGES do
		falsy(pageIds[data.id], `page id {data.id} used twice`)
		pageIds[data.id] = true
		truthy(#data.entries > 0 and data.coins > 0, data.id)
		for _, id in data.entries do
			truthy(table.find(known[data.kind], id), `{id} on page {data.id} is a known {data.kind}`)
			falsy(seen[id], `{id} is on two pages`)
			seen[id] = true
		end
	end
	for kind, ids in known do
		for _, id in ids do
			truthy(seen[id], `{kind} {id} is on a page`)
		end
	end
end)

test("a save written by this version always reads back the same ids", function()
	-- Fails if a list is reordered or a rarity letter changes: either would scramble live saves.
	local ids = string.split(
		"Dove Olive Magen Statesman Lion Golem Mole CamelCalf Fennec Hedgehog Ibex Hoopoe "
			.. "Gecko CrystalSnail DesertMouse PebbleBeetle SandLizard ClayPot "
			.. "LavaSalamander GemTurtle ShovelPup GoldenCub CoreDragon ShrineSpirit",
		" "
	)
	local rarities = string.split("Common Uncommon Rare Legendary Mythical Divine Mystic", " ")
	local profile = TestKit.profile({
		collection = { pet = "CURLMDYCURLMDYCURLMDYCUR", material = "110100", vein = "001011", pages = {} },
	})
	for index, id in ids do
		equal(entry(profile, id).best, rarities[(index - 1) % 7 + 1], id)
	end
	for id, found in { Dirt = true, Clay = true, Stone = false, DeepRock = true, Magma = false, Israel = false } do
		equal(entry(profile, id).found, found, id)
	end
	for id, found in { Coal = false, Iron = false, Gold = true, Emerald = false, Diamond = true, IsraelCrystal = true } do
		equal(entry(profile, id).found, found, id)
	end
end)

-- record ----------------------------------------------------------------------

test("record reports a first find once and keeps the best rarity by order", function()
	local draft = TestKit.profile()
	equal(Collection.record(draft, { items = { ["pet:Dove:Rare"] = 1 } }, NOW), { new = { "Dove" }, pages = {} })
	equal(Collection.record(draft, { items = { ["pet:Dove:Common"] = 1 } }, NOW), nil, "a worse copy is no news")
	equal(entry(draft, "Dove").best, "Rare", "a worse copy does not lower it")
	for _, rarity in { "Legendary", "Mythical", "Divine", "Mystic" } do
		equal(Collection.record(draft, { items = { [`pet:Dove:{rarity}`] = 1 } }, NOW), nil)
		equal(entry(draft, "Dove").best, rarity, "a better copy raises it")
	end
	equal(foundCount(draft), 1)
end)

test("two copies in one bag count as one find at the better rarity", function()
	local draft = TestKit.profile()
	local finds = Collection.record(draft, { items = { ["pet:Lion:Mystic"] = 1, ["pet:Lion:Mythical"] = 4 } }, NOW)
	equal(finds, { new = { "Lion" }, pages = {} })
	equal(entry(draft, "Lion").best, "Mystic")
end)

test("record takes materials and veins, with or without a space in the name", function()
	local draft = TestKit.profile()
	Collection.record(draft, { resources = { Dirt = 3, Clay = 1 }, vein = "Coal" }, NOW)
	Collection.record(draft, { vein = "Israel Crystal" }, NOW)
	for _, id in { "Dirt", "Clay", "Coal", "IsraelCrystal" } do
		truthy(entry(draft, id).found, id)
	end
	equal(entry(draft, "Dirt").best, nil, "materials have no rarity")
	equal(foundCount(draft), 4)
	equal(Collection.record(draft, { resources = { Dirt = 9 }, vein = "Coal" }, NOW), nil, "nothing new")
end)

test("malformed item keys and empty stacks record nothing", function()
	local draft = TestKit.profile()
	local bad = {
		"", "pet", "pet:", "pet:Dove", "pet:Dove:", "pet::Common", ":Dove:Common", "pet:Dove:Common:x", "pet:Dove:Common:",
		"hat:Dove:Common", "Pet:Dove:Common", "pet:dove:Common", "pet:Dove:common", "pet:Dove:Shiny", "pet:Unicorn:Common",
		" pet:Dove:Common", "pet:Dove:Common ", "pet:Dirt:Common", "pet:Dove:C",
	}
	local items: any = { [1] = 1, [true] = 1, [1.5] = 1 }
	for _, key in bad do
		items[key] = 1
	end
	equal(Collection.record(draft, { items = items }, NOW), nil)
	for _, count in { 0, -1, 0 / 0, "3", false, {} } :: { any } do
		equal(Collection.record(draft, { items = { ["pet:Dove:Common"] = count }, resources = { Dirt = count } }, NOW), nil)
	end
	equal(foundCount(draft), 0)
end)

test("a hook with garbage facts never throws, so it cannot break a dig", function()
	local draft = TestKit.profile()
	for _, junk in TestKit.garbage do
		equal(Collection.record(draft, junk, NOW), nil)
		equal(Collection.record(draft, { items = junk, resources = junk, vein = junk }, NOW), nil)
	end
	equal(Collection.record(draft, nil :: any, NOW), nil)
	equal(draft.collection, Collection.default())
end)

test("record repairs a missing or broken field and touches nothing else", function()
	for _, junk in TestKit.garbage do
		local draft = TestKit.profile({ coins = 5, items = { ["pet:Mole:Common"] = 2 }, collection = junk })
		Collection.record(draft, { items = { ["pet:Mole:Common"] = 1 } }, NOW)
		equal(entry(draft, "Mole").best, "Common")
		draft.collection = junk
		equal(draft, TestKit.profile({ coins = 5, items = { ["pet:Mole:Common"] = 2 }, collection = junk }))
	end
end)

-- Permanence and backfill -------------------------------------------------------

test("selling, merging, trading away and rebirth never remove an entry", function()
	local draft = TestKit.profile({ items = { ["pet:Dove:Divine"] = 1, ["pet:Ibex:Common"] = 3 }, resources = { Magma = 4 } })
	Collection.scan(draft)
	draft.items = { ["pet:Ibex:Uncommon"] = 1 }
	draft.resources = {}
	draft.rebirths = 1
	Collection.scan(draft)
	equal(entry(draft, "Dove").best, "Divine", "traded away")
	equal(entry(draft, "Ibex").best, "Uncommon", "merged up")
	truthy(entry(draft, "Magma").found, "resources cleared by rebirth")
end)

test("scan backfills the bag, the equipped pet and resources, then has nothing left to say", function()
	local draft = TestKit.profile({
		items = { ["pet:Dove:Rare"] = 2, ["hat:Kippah:Common"] = 1 },
		pet = "pet:Hoopoe:Mythical",
		resources = { Dirt = 12, Stone = 0, Gold = 1 },
	})
	local finds = Collection.scan(draft) :: any
	table.sort(finds.new)
	equal(finds.new, { "Dirt", "Dove", "Gold", "Hoopoe" })
	equal(entry(draft, "Hoopoe").best, "Mythical")
	equal(draft.items, { ["pet:Dove:Rare"] = 2, ["hat:Kippah:Common"] = 1 }, "the bag is only read")
	equal(Collection.scan(draft), nil, "second join")
end)

test("scan survives a profile full of garbage", function()
	for _, junk in TestKit.garbage do
		local draft = TestKit.profile({ items = junk, resources = junk, pet = junk, collection = junk })
		equal(Collection.scan(draft), nil)
		equal(draft.collection, Collection.default())
	end
end)

-- Claiming ----------------------------------------------------------------------

test("a page pays once, and only when it is finished", function()
	local draft = TestKit.profile({ coins = 100, items = bag({ "Dove", "Olive", "Magen", "Statesman", "Lion" }, "Mystic") })
	Collection.scan(draft)
	local before = TestKit.copy(draft)
	falsy(Collection.canClaim(draft, "PetEgg"))
	equal(Collection.claim(draft, "PetEgg"), nil, "five of six")
	equal(draft, before, "a refused claim changes nothing")

	equal(Collection.record(draft, { items = bag({ "Golem" }, "Common") }, NOW), { new = { "Golem" }, pages = { "PetEgg" } })
	equal(draft.coins, 100, "finishing a page does not pay by itself")
	truthy(Collection.canClaim(draft, "PetEgg"))
	equal(Collection.claim(draft, "PetEgg"), 2500)
	equal(draft.coins, 2600)
	falsy(Collection.canClaim(draft, "PetEgg"))
	equal(Collection.claim(draft, "PetEgg"), nil, "second claim")
	equal(draft.coins, 2600)
end)

test("no sequence of trades, scans and saves makes a claimed page pay again", function()
	local draft = TestKit.profile({ items = bag(PET_EGG, "Common") })
	Collection.scan(draft)
	Collection.claim(draft, "PetEgg")
	draft.items = {}
	draft.collection = Collection.sanitize(TestKit.copy(draft.collection))
	Collection.scan(draft)
	equal(Collection.record(draft, { items = bag(PET_EGG, "Mystic") }, NOW), nil, "all six again, better")
	equal(Collection.claim(draft, "PetEgg"), nil)
	equal(draft.coins, 2500)
end)

test("a claimed page that gains a pet stays claimed and never pays twice", function()
	local draft = TestKit.profile({ items = bag(PET_EGG, "Common") })
	Collection.scan(draft)
	Collection.claim(draft, "PetEgg")
	withExtraPet("PetEgg", "Mole", function()
		draft.collection = Collection.sanitize(draft.collection)
		local shown = page(draft, "PetEgg")
		equal({ shown.found, shown.total, shown.claimed, shown.ready }, { 6, 7, true, false })
		equal(Collection.claim(draft, "PetEgg"), nil)
		equal(Collection.record(draft, { items = bag({ "Mole" }, "Common") }, NOW), { new = { "Mole" }, pages = {} })
		equal(page(draft, "PetEgg").found, 7)
		equal(Collection.claim(draft, "PetEgg"), nil, "the seventh pet does not reopen it")
	end)
	equal(draft.coins, 2500)
end)

test("a page finished but not claimed before it gained a pet still pays, once", function()
	local draft = TestKit.profile({ items = bag(PET_EGG, "Common") })
	Collection.scan(draft)
	withExtraPet("PetEgg", "Mole", function()
		draft.collection = Collection.sanitize(draft.collection)
		equal(page(draft, "PetEgg").ready, true)
		equal(Collection.claim(draft, "PetEgg"), 2500)
		equal(Collection.claim(draft, "PetEgg"), nil)
	end)
	equal(draft.coins, 2500)
end)

test("rewards scale with rebirths, round to 10 and stop at the coin cap", function()
	local function paid(overrides: any): (number?, number)
		local draft = TestKit.profile(overrides)
		draft.items = bag(PET_EGG, "Common")
		Collection.scan(draft)
		return Collection.claim(draft, "PetEgg"), draft.coins
	end
	equal(paid({ rebirths = 1 }), 7850) -- 2500 * 2^1.65 = 7845.3
	equal(paid({ rebirths = 1, passes = { DoubleCoins = true }, boosts = { "x" } }), 7850, "no pass or boost multiplier")
	equal(select(2, paid({ coins = 1e12 - 5 })), 1e12)
	equal(select(2, paid({ coins = 0, rebirths = 1e9 })), 1e12)
	for _, junk in { -3, 0 / 0, "2", {} } :: { any } do
		equal(paid({ rebirths = junk }), 2500, "broken rebirth count pays the base")
	end
end)

test("unknown pages pay nothing", function()
	local draft = TestKit.profile({ items = bag(PET_EGG, "Common") })
	Collection.scan(draft)
	for _, junk in TestKit.garbage do
		falsy(Collection.canClaim(draft, junk))
		equal(Collection.claim(draft, junk), nil)
	end
	equal(Collection.claim(draft, nil), nil)
	equal(draft.coins, 0)
end)

-- Saved field -------------------------------------------------------------------

local function assertValid(saved: any, note: string)
	truthy(string.match(saved.pet, "^[0CURLMDY]+$") and #saved.pet == #Collection.PETS, `{note}: pet`)
	truthy(string.match(saved.material, "^[01]+$") and #saved.material == #Collection.MATERIALS, `{note}: material`)
	truthy(string.match(saved.vein, "^[01]+$") and #saved.vein == #Collection.VEINS, `{note}: vein`)
	for id, mark in saved.pages do
		truthy(Collection.findPage(id) and (mark == 1 or mark == 2), `{note}: pages`)
	end
	equal(Collection.sanitize(saved), saved, `{note}: sanitizing twice changes nothing`)
end

test("sanitize turns any garbage into a valid, empty field", function()
	equal(Collection.sanitize(nil), Collection.default())
	for index, junk in TestKit.garbage do
		equal(Collection.sanitize(junk), Collection.default(), `garbage {index}`)
		local inside = Collection.sanitize({ pet = junk, material = junk, vein = junk, pages = junk })
		equal(inside, Collection.default(), `garbage {index} inside`)
		assertValid(Collection.sanitize({ pages = { PetEgg = junk, [`x{index}`] = 2 } }), `garbage {index} as a mark`)
	end
	assertValid(Collection.sanitize({ pet = string.rep("C\0\u{1F54A}%", 5000) }), "long binary text")
	equal(Collection.sanitize({ pages = { PetEgg = 3, Retired = 2 } }).pages, {}, "unknown mark and unknown page")
end)

test("damage in one place never costs progress somewhere else", function()
	local raw = { pet = "C?R", material = 7, vein = "1x1", pages = { PetEgg = 2, Veins = "2" } }
	local copy = TestKit.copy(raw)
	local clean = Collection.sanitize(raw)
	equal(clean.pet, "C0R" .. string.rep("0", 21), "short text from before pets were added is padded")
	equal({ clean.material, clean.vein }, { "000000", "101000" })
	equal(clean.pages, { PetEgg = 2 })
	equal(raw, copy, "input untouched")
	truthy(clean.pages ~= raw.pages, "no shared table")
end)

test("default gives every player their own table", function()
	local first = Collection.default()
	first.pages.PetEgg = 2
	equal(Collection.default().pages, {})
end)

test("a full collection stays under 160 bytes in the save", function()
	local function jsonSize(value: any): number
		if type(value) ~= "table" then
			return #tostring(value) + (if type(value) == "string" then 2 else 0)
		end
		local size = 2
		for key, item in value do
			size += #`"{key}":,` + jsonSize(item)
		end
		return size
	end
	local items = bag(Collection.PETS, "Mystic")
	local draft = TestKit.profile({ items = items, resources = { Dirt = 1, Clay = 1, Stone = 1, DeepRock = 1, Magma = 1, Israel = 1 } })
	Collection.scan(draft)
	for _, vein in Collection.VEINS do
		Collection.record(draft, { vein = vein }, NOW)
	end
	for _, data in Collection.PAGES do
		truthy(Collection.claim(draft, data.id), data.id)
	end
	equal(foundCount(draft), 36)
	truthy(jsonSize(draft.collection) < 160, `{jsonSize(draft.collection)} bytes`)
end)

-- view --------------------------------------------------------------------------

test("view shows progress per page and counts the rewards waiting", function()
	local profile = TestKit.profile({ rebirths = 1, items = bag(PET_EGG, "Rare"), resources = { Dirt = 1, Clay = 1 } })
	Collection.scan(profile)
	local before = TestKit.copy(profile)
	local view = Collection.view(profile)
	equal(#view.pages, #Collection.PAGES)
	equal(view.ready, 1)
	local pets, materials = page(profile, "PetEgg"), page(profile, "Materials")
	equal({ pets.found, pets.total, pets.ready, pets.claimed, pets.coins }, { 6, 6, true, false, 7850 })
	equal(pets.entries[1], { id = "Dove", found = true, best = "Rare" })
	equal({ materials.found, materials.total, materials.ready }, { 2, 6, false })
	equal(profile, before, "view only reads")
	Collection.claim(profile, "PetEgg")
	equal({ Collection.view(profile).ready, page(profile, "PetEgg").claimed }, { 0, true })
end)

test("view works before the field exists", function()
	local view = Collection.view(TestKit.profile())
	equal(view.ready, 0)
	equal(view.pages[1].found, 0)
end)

-- Service -----------------------------------------------------------------------

local function setup(overrides: any): (any, any, any)
	local game = TestKit.game()
	return game, game.player("Noa", TestKit.profile(overrides)), CollectionIndexService.new(game.deps(Collection))
end

test("join backfills an old save with one toast, and later joins are silent", function()
	local game, player, service = setup({ items = bag({ "Dove", "Mole", "Gecko" }, "Common") })
	service.join(player)
	equal(foundCount(game.profiles[player]), 3)
	equal(#game.toasts, 1)
	service.join(player)
	equal(#game.toasts, 1)
end)

test("a claim pays, tells the player and pays nothing the second time", function()
	local game, player, service = setup({ items = bag(PET_EGG, "Common") })
	service.join(player)
	local updates, toasts = game.updates, #game.toasts
	truthy(service.handle(player, CLAIM))
	truthy(service.handle(player, CLAIM))
	equal(game.profiles[player].coins, 2500)
	equal(game.updates - updates, 1, "the repeat never reaches update, so State is not pushed")
	equal(#game.toasts - toasts, 1)
	equal(#game.feedbacks, 1)
	equal(game.feedbacks[1].payload, { kind = "collectionPage", page = "PetEgg", coins = 2500 })
end)

test("the update decides, not the earlier read", function()
	local game = TestKit.game()
	local player = game.player("Noa", TestKit.profile({ items = bag(PET_EGG, "Common") }))
	local deps = game.deps(Collection)
	Collection.scan(game.profiles[player])
	local stale = TestKit.copy(game.profiles[player])
	deps.read = function()
		return stale
	end
	local service = CollectionIndexService.new(deps)
	service.handle(player, CLAIM)
	service.handle(player, CLAIM)
	equal(game.profiles[player].coins, 2500)
	equal(#game.toasts, 1)
end)

test("garbage payloads change nothing and never push State", function()
	local game, player, service = setup({ items = bag(PET_EGG, "Common") })
	service.join(player)
	local before, updates = TestKit.copy(game.profiles[player]), game.updates
	falsy(service.handle(player, nil))
	falsy(service.handle(player, { kind = "sell" }))
	truthy(service.handle(player, { kind = CLAIM.kind }))
	truthy(service.handle(player, { kind = CLAIM.kind, page = "Veins" }), "unfinished page")
	for _, junk in TestKit.garbage do
		falsy(service.handle(player, junk))
		falsy(service.handle(player, { kind = junk, page = "PetEgg" }))
		truthy(service.handle(player, { kind = CLAIM.kind, page = junk }))
	end
	equal(game.profiles[player], before)
	equal(game.updates, updates)
end)

test("a player whose profile is not loaded is ignored", function()
	local game, _, service = setup(nil)
	local stranger = { Name = "Stranger", UserId = 1 }
	service.join(stranger)
	truthy(service.handle(stranger, CLAIM))
	equal({ #game.toasts, #game.feedbacks, game.updates }, { 0, 0, 0 })
end)

test("a hook inside someone else's update gives one toast, about the page when one is finished", function()
	local game, player, service = setup({ items = bag({ "Dove", "Olive", "Magen", "Statesman" }, "Common") })
	service.join(player)
	table.clear(game.toasts)
	for _, id in { "Lion", "Golem", "Golem", "CamelCalf" } do
		local finds
		game.deps(Collection).update(player, function(draft)
			finds = Collection.record(draft, { items = bag({ id }, "Common") }, NOW)
		end)
		service.announce(player, finds)
	end
	equal(#game.toasts, 3, "the second Golem is not news")
	truthy(string.find(game.toasts[1].text, "Lion", 1, true))
	truthy(string.find(game.toasts[2].text, "Pet Egg", 1, true))
	truthy(string.find(game.toasts[3].text, "Camel Calf", 1, true))
end)

-- Title -------------------------------------------------------------------------

local function finished(): any
	local profile = TestKit.profile({ items = bag(Collection.PETS, "Common") })
	for _, id in Collection.MATERIALS do
		profile.resources[id] = 1
	end
	for _, vein in Collection.VEINS do
		Collection.record(profile, { vein = vein }, NOW)
	end
	Collection.scan(profile)
	return profile
end

local function claimAll(service: any, player: any)
	for _, data in Collection.PAGES do
		service.handle(player, { kind = "claimCollectionPage", page = data.id })
	end
end

test("the last claim grants the title inside the same update, and earlier claims do not", function()
	local game = TestKit.game()
	local player = game.player("Noa", finished())
	local deps, updatesAtGrant = game.deps(Collection), {}
	deps.grantTitle = function(draft: any, titleId: string)
		draft.titles = { titleId }
		table.insert(updatesAtGrant, game.updates)
	end
	local service = CollectionIndexService.new(deps)
	claimAll(service, player)
	claimAll(service, player)
	equal(updatesAtGrant, { #Collection.PAGES - 1 }, "granted once, before the last claim committed")
	equal(game.profiles[player].titles, { "Curator" })
	equal(game.updates, #Collection.PAGES)
	equal(#game.toasts, #Collection.PAGES, "still one toast per claim")
end)

test("if granting the title fails, the last claim is not used up", function()
	local game = TestKit.game()
	local player = game.player("Noa", finished())
	local deps, broken = game.deps(Collection), true
	deps.grantTitle = function(draft: any, titleId: string)
		if broken then
			error("titles are down")
		end
		draft.titles = { titleId }
	end
	local service = CollectionIndexService.new(deps)
	pcall(claimAll, service, player)
	local coins = game.profiles[player].coins
	equal(Collection.view(game.profiles[player]).ready, 1)
	broken = false
	claimAll(service, player)
	truthy(game.profiles[player].coins > coins)
	equal(game.profiles[player].titles, { "Curator" })
end)

test("without a titles system every page still pays, and the title arrives on a later join", function()
	local game = TestKit.game()
	local player = game.player("Noa", finished())
	claimAll(CollectionIndexService.new(game.deps(Collection)), player)
	truthy(Collection.allClaimed(game.profiles[player]))
	local toasts, deps = #game.toasts, game.deps(Collection)
	deps.grantTitle = function(draft: any, titleId: string)
		draft.titles = { titleId }
	end
	CollectionIndexService.new(deps).join(player)
	equal(game.profiles[player].titles, { "Curator" })
	equal(#game.toasts, toasts, "no pop-up on join")
end)

-- Edited pages and damaged coins --------------------------------------------------

test("a page that loses its last missing pet becomes claimable on the next join", function()
	local draft = TestKit.profile({ items = bag(PET_EGG, "Common") })
	withExtraPet("PetEgg", "Mole", function()
		equal((Collection.scan(draft) :: any).pages, {})
		falsy(Collection.canClaim(draft, "PetEgg"))
	end)
	equal(Collection.scan(draft), { new = {}, pages = { "PetEgg" } })
	truthy(Collection.canClaim(draft, "PetEgg"))
end)

test("a claim on a damaged coin balance still leaves a valid balance", function()
	for _, junk in TestKit.garbage do
		local draft = TestKit.profile({ items = bag(PET_EGG, "Common") })
		draft.coins = junk
		Collection.scan(draft)
		local paid = Collection.claim(draft, "PetEgg")
		truthy(paid and paid >= 0 and paid <= 2500, "paid")
		truthy(draft.coins >= 0 and draft.coins <= 1e12, "balance")
	end
end)

TestKit.finish("Collection")
