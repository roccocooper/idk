--!strict
-- The collection book: every pet, layer material and vein a player has ever had.
local Collection = {}

export type Page = { id: string, name: string, kind: string, coins: number, entries: { string } }
export type Saved = { pet: string, material: string, vein: string, pages: { [string]: number } }
export type Finds = { new: { string }, pages: { string } }

Collection.FIELD = "collection"
Collection.TITLE = "Curator"

-- Saves store one character per id, by position in these three lists.
-- Add new ids at the end. Never reorder, rename or remove one.
Collection.PETS = {
	"Dove", "Olive", "Magen", "Statesman", "Lion", "Golem",
	"Mole", "CamelCalf", "Fennec", "Hedgehog", "Ibex", "Hoopoe",
	"Gecko", "CrystalSnail", "DesertMouse", "PebbleBeetle", "SandLizard", "ClayPot",
	"LavaSalamander", "GemTurtle", "ShovelPup", "GoldenCub", "CoreDragon", "ShrineSpirit",
} :: { string }
Collection.MATERIALS = { "Dirt", "Clay", "Stone", "DeepRock", "Magma", "Israel" } :: { string }
Collection.VEINS = { "Coal", "Iron", "Gold", "Emerald", "Diamond", "IsraelCrystal" } :: { string }

-- Worst to best. RARITY_MARKS holds the saved letter for each, after "0" for not found.
Collection.RARITIES = { "Common", "Uncommon", "Rare", "Legendary", "Mythical", "Divine", "Mystic" } :: { string }
local RARITY_MARKS = "0CURLMDY"

-- Entries, names and coins are free to edit. A page id is saved, so it must never change.
-- Only the Pet Egg list is confirmed. DeepEgg and CoreEgg are a guess: check them against Config.Eggs.
Collection.PAGES = {
	{
		id = "PetEgg", name = "Pet Egg", kind = "pet", coins = 2500,
		entries = { "Dove", "Olive", "Magen", "Statesman", "Lion", "Golem" },
	},
	{
		id = "DeepEgg", name = "Deep Egg", kind = "pet", coins = 12500,
		entries = {
			"Mole", "CamelCalf", "Fennec", "Hedgehog", "Ibex", "Hoopoe",
			"Gecko", "CrystalSnail", "DesertMouse", "PebbleBeetle", "SandLizard", "ClayPot",
		},
	},
	{
		id = "CoreEgg", name = "Core Egg", kind = "pet", coins = 60000,
		entries = { "LavaSalamander", "GemTurtle", "ShovelPup", "GoldenCub", "CoreDragon", "ShrineSpirit" },
	},
	{
		id = "Materials", name = "Materials", kind = "material", coins = 20000,
		entries = { "Dirt", "Clay", "Stone", "DeepRock", "Magma", "Israel" },
	},
	{
		id = "Veins", name = "Veins", kind = "vein", coins = 30000,
		entries = { "Coal", "Iron", "Gold", "Emerald", "Diamond", "IsraelCrystal" },
	},
} :: { Page }

local MAX_COINS = 1e12
local READY, CLAIMED = 1, 2

local KINDS: { [string]: { ids: { string }, marks: string } } = {
	pet = { ids = Collection.PETS, marks = RARITY_MARKS },
	material = { ids = Collection.MATERIALS, marks = "01" },
	vein = { ids = Collection.VEINS, marks = "01" },
}

local function cleanMarks(raw: any, kind: string): string
	local marks = KINDS[kind].marks
	local text = if type(raw) == "string" then raw else ""
	local out = {}
	for index in KINDS[kind].ids do
		local mark = string.sub(text, index, index)
		out[index] = if mark ~= "" and string.find(marks, mark, 1, true) then mark else "0"
	end
	return table.concat(out)
end

-- 0 when not found, otherwise 1 for the worst rarity and up.
local function rankOf(saved: Saved, kind: string, id: string): number
	local index = table.find(KINDS[kind].ids, id)
	if not index then
		return 0
	end
	local mark = string.sub((saved :: any)[kind], index, index)
	return (string.find(KINDS[kind].marks, mark, 1, true) or 1) - 1
end

local function raise(saved: Saved, finds: Finds, kind: string, id: string, rank: number)
	local index = table.find(KINDS[kind].ids, id)
	local old = rankOf(saved, kind, id)
	if not index or rank <= old then
		return
	end
	local fields = saved :: any
	local text: string = fields[kind]
	local mark = string.sub(KINDS[kind].marks, rank + 1, rank + 1)
	fields[kind] = string.sub(text, 1, index - 1) .. mark .. string.sub(text, index + 1)
	if old == 0 then
		table.insert(finds.new, id)
	end
end

local function addPet(saved: Saved, finds: Finds, key: any)
	if type(key) ~= "string" then
		return
	end
	local id, rarity = string.match(key, "^pet:(%w+):(%w+)$")
	local rank = if rarity then table.find(Collection.RARITIES, rarity) else nil
	if id and rank then
		raise(saved, finds, "pet", id, rank)
	end
end

-- The notes write "Israel Crystal" with a space, so spaces are ignored in these names.
local function addNamed(saved: Saved, finds: Finds, kind: string, name: any)
	if type(name) == "string" then
		raise(saved, finds, kind, (string.gsub(name, " ", "")), 1)
	end
end

local function held(count: any): boolean
	return type(count) == "number" and count >= 1
end

local function addStacks(saved: Saved, finds: Finds, items: any, resources: any)
	if type(items) == "table" then
		for key, count in items do
			if held(count) then
				addPet(saved, finds, key)
			end
		end
	end
	if type(resources) == "table" then
		for name, count in resources do
			if held(count) then
				addNamed(saved, finds, "material", name)
				addNamed(saved, finds, "vein", name) -- the bag may hold vein units such as Gold
			end
		end
	end
end

local function countFound(saved: Saved, page: Page): number
	local found = 0
	for _, id in page.entries do
		if rankOf(saved, page.kind, id) > 0 then
			found += 1
		end
	end
	return found
end

-- A finished page is marked at once, so a pet added to it later can't take the reward back.
local function commit(draft: any, saved: Saved, finds: Finds): Finds?
	for _, page in Collection.PAGES do
		if not saved.pages[page.id] and countFound(saved, page) == #page.entries then
			saved.pages[page.id] = READY
			table.insert(finds.pages, page.id)
		end
	end
	draft.collection = saved
	return if #finds.new + #finds.pages > 0 then finds else nil
end

local function reward(page: Page, rebirths: any): number
	local count = if type(rebirths) == "number" and rebirths > 0 then rebirths else 0
	return math.min(math.round(page.coins * (count + 1) ^ 1.65 / 10) * 10, MAX_COINS)
end

function Collection.default(): Saved
	return Collection.sanitize(nil)
end

function Collection.sanitize(raw: any, _profile: any?, _now: number?): Saved
	local source: any = if type(raw) == "table" then raw else {}
	local marks: any = if type(source.pages) == "table" then source.pages else {}
	local pages: { [string]: number } = {}
	for _, page in Collection.PAGES do
		local mark = marks[page.id]
		if mark == READY or mark == CLAIMED then
			pages[page.id] = mark
		end
	end
	return {
		pet = cleanMarks(source.pet, "pet"),
		material = cleanMarks(source.material, "material"),
		vein = cleanMarks(source.vein, "vein"),
		pages = pages,
	}
end

function Collection.findPage(id: any): Page?
	for _, page in Collection.PAGES do
		if page.id == id then
			return page
		end
	end
	return nil
end

-- "CamelCalf" -> "Camel Calf"
function Collection.displayName(id: string): string
	return (string.gsub(id, "(%l)(%u)", "%1 %2"))
end

-- Reads `items`, `resources` and `vein` from the facts table.
function Collection.record(draft: any, facts: any, _now: number?): Finds?
	local saved = Collection.sanitize(draft.collection)
	local finds: Finds = { new = {}, pages = {} }
	if type(facts) == "table" then
		addStacks(saved, finds, facts.items, facts.resources)
		addNamed(saved, finds, "vein", facts.vein)
	end
	return commit(draft, saved, finds)
end

-- Backfill from what the player is holding right now.
function Collection.scan(draft: any): Finds?
	local saved = Collection.sanitize(draft.collection)
	local finds: Finds = { new = {}, pages = {} }
	addStacks(saved, finds, draft.items, draft.resources)
	addPet(saved, finds, draft.pet)
	return commit(draft, saved, finds)
end

function Collection.canClaim(profile: any, pageId: any): boolean
	local page = Collection.findPage(pageId)
	return page ~= nil and Collection.sanitize(profile.collection).pages[page.id] == READY
end

-- Returns the coins added, or nil when there is nothing to claim.
function Collection.claim(draft: any, pageId: any): number?
	local page = Collection.findPage(pageId)
	if not page or not Collection.canClaim(draft, pageId) then
		return nil
	end
	local saved = Collection.sanitize(draft.collection)
	saved.pages[page.id] = CLAIMED
	draft.collection = saved
	local before = if type(draft.coins) == "number" and draft.coins > 0 then math.min(draft.coins, MAX_COINS) else 0
	draft.coins = math.min(before + reward(page, draft.rebirths), MAX_COINS)
	return draft.coins - before
end

function Collection.allClaimed(profile: any): boolean
	local saved = Collection.sanitize(profile.collection)
	for _, page in Collection.PAGES do
		if saved.pages[page.id] ~= CLAIMED then
			return false
		end
	end
	return true
end

-- Needs only `collection` and `rebirths`, so the client can call it too.
function Collection.view(profile: any, _now: number?): any
	local saved = Collection.sanitize(profile.collection)
	local pages, ready = {}, 0
	for _, page in Collection.PAGES do
		local entries = {}
		for _, id in page.entries do
			local rank = rankOf(saved, page.kind, id)
			table.insert(entries, {
				id = id,
				found = rank > 0,
				best = if page.kind == "pet" then Collection.RARITIES[rank] else nil,
			})
		end
		local mark = saved.pages[page.id]
		if mark == READY then
			ready += 1
		end
		table.insert(pages, {
			id = page.id,
			name = page.name,
			kind = page.kind,
			coins = reward(page, profile.rebirths),
			found = countFound(saved, page),
			total = #page.entries,
			ready = mark == READY,
			claimed = mark == CLAIMED,
			entries = entries,
		})
	end
	return { pages = pages, ready = ready }
end

return Collection
