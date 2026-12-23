--!strict
-- Cosmetic names players unlock and wear overhead. No stat bonus. See docs/Titles.md.
local Titles = {}

Titles.FIELD = "titles"

export type Title = {
	id: string,
	name: string,
	rarity: string,
	how: string,
	source: string,
	-- Set to true to stop new unlocks. Players who own it keep it and can still wear it.
	retired: boolean?,
}
export type Saved = { owned: { [string]: boolean }, equipped: string? }
export type Display = { text: string, rarity: string, color: string }
export type Result = { new: { string } }
export type View = { equipped: string?, owned: { string } }
export type MenuRow = {
	id: string,
	name: string,
	rarity: string,
	color: string,
	how: string,
	owned: boolean,
	equipped: boolean,
}

-- Hex strings, for Color3.fromHex.
Titles.COLORS = {
	Common = "#FFFFFF",
	Uncommon = "#7CF29A",
	Rare = "#6EC6FF",
	Legendary = "#FFC94A",
	Mythical = "#FF8AD8",
	Divine = "#FFF07A",
	Mystic = "#C9A2FF",
} :: { [string]: string }

-- Menu order. Never delete a row or rename an id that has shipped: mark it retired instead.
Titles.CATALOGUE = {
	{ id = "NewDigger", name = "New Digger", rarity = "Common", source = "Profile", how = "Everyone starts with this one!" },
	{ id = "ClayBreaker", name = "Clay Breaker", rarity = "Common", source = "Profile", how = "Dig down to the Clay layer." },
	{ id = "StoneBreaker", name = "Stone Breaker", rarity = "Uncommon", source = "Profile", how = "Dig down to the Stone layer." },
	{ id = "CoreSeeker", name = "Core Seeker", rarity = "Rare", source = "Profile", how = "Dig down to the Magma Core." },
	{ id = "JourneyComplete", name = "Journey Complete", rarity = "Legendary", source = "Profile", how = "Dig all the way to Israel!" },
	{ id = "Reborn", name = "Reborn", rarity = "Uncommon", source = "Profile", how = "Rebirth for the first time." },
	{ id = "ThriceReborn", name = "Thrice Reborn", rarity = "Rare", source = "Profile", how = "Rebirth 3 times." },
	{ id = "CoreRiftRunner", name = "Core Rift Runner", rarity = "Legendary", source = "Profile", how = "Rebirth 6 times and open the Core Rift." },
	{ id = "TenTimesReborn", name = "Ten Times Reborn", rarity = "Mythical", source = "Profile", how = "Rebirth 10 times." },

	{ id = "DeepDigger", name = "Deep Digger", rarity = "Legendary", source = "Achievements", how = "Finish every deepest dig achievement." },
	{ id = "TonOfDirt", name = "Ton of Dirt", rarity = "Legendary", source = "Achievements", how = "Finish every mining achievement." },
	{ id = "MarketMaster", name = "Market Master", rarity = "Legendary", source = "Achievements", how = "Finish every selling achievement." },
	{ id = "VeinHunter", name = "Vein Hunter", rarity = "Legendary", source = "Achievements", how = "Finish every vein achievement." },
	{ id = "PetFriend", name = "Pet Friend", rarity = "Legendary", source = "Achievements", how = "Finish every pet hatching achievement." },
	{ id = "MergeMaster", name = "Merge Master", rarity = "Legendary", source = "Achievements", how = "Finish every merging achievement." },
	{ id = "QuestHero", name = "Quest Hero", rarity = "Legendary", source = "Achievements", how = "Finish every daily quest achievement." },
	{ id = "CrateCracker", name = "Crate Cracker", rarity = "Legendary", source = "Achievements", how = "Finish every crate achievement." },

	{ id = "Curator", name = "Curator", rarity = "Mythical", source = "Collection", how = "Claim every page of your Collection." },
	{ id = "Archaeologist", name = "Archaeologist", rarity = "Mythical", source = "Treasures", how = "Complete all six treasure sets." },

	{ id = "Lamplighter", name = "Lamplighter", rarity = "Rare", source = "SeasonalEvents", how = "Finish the Hanukkah event." },
	{ id = "Merrymaker", name = "Merrymaker", rarity = "Rare", source = "SeasonalEvents", how = "Finish the Purim event." },
	{ id = "TreePlanter", name = "Tree Planter", rarity = "Rare", source = "SeasonalEvents", how = "Finish the Tu BiShvat event." },
	{ id = "WayfarerOfSpring", name = "Wayfarer of Spring", rarity = "Rare", source = "SeasonalEvents", how = "Finish the Pesach event." },
	{ id = "BlueAndWhite", name = "Blue and White", rarity = "Rare", source = "SeasonalEvents", how = "Finish the Yom HaAtzmaut event." },
	{ id = "SukkahBuilder", name = "Sukkah Builder", rarity = "Rare", source = "SeasonalEvents", how = "Finish the Sukkot event." },
	{ id = "SummerDigger", name = "Summer Digger", rarity = "Rare", source = "SeasonalEvents", how = "Finish the summer dig festival." },
} :: { Title }

type Rung = { at: number, id: string }

-- Each ladder is sorted from the lowest value up; climb stops at the first rung out of reach.
local DEPTH: { Rung } = {
	{ at = 200, id = "ClayBreaker" },
	{ at = 440, id = "StoneBreaker" },
	{ at = 1040, id = "CoreSeeker" },
}
local REBIRTHS: { Rung } = {
	{ at = 1, id = "Reborn" },
	{ at = 3, id = "ThriceReborn" },
	{ at = 6, id = "CoreRiftRunner" },
	{ at = 10, id = "TenTimesReborn" },
}

local byId: { [string]: Title } = {}
for _, title in Titles.CATALOGUE do
	byId[title.id] = title
end

-- Accepts "ClayBreaker" and "title:ClayBreaker". Nil for anything else.
function Titles.find(titleId: any): Title?
	if type(titleId) ~= "string" then
		return nil
	end
	local title = byId[titleId]
	if title == nil and string.sub(titleId, 1, 6) == "title:" then
		title = byId[string.sub(titleId, 7)]
	end
	return title
end

function Titles.default(): Saved
	return { owned = {}, equipped = nil }
end

function Titles.sanitize(raw: any, _profile: any?, _now: number?): Saved
	local clean = Titles.default()
	if type(raw) ~= "table" then
		return clean
	end
	if type(raw.owned) == "table" then
		for _, title in Titles.CATALOGUE do
			if raw.owned[title.id] == true then
				clean.owned[title.id] = true
			end
		end
	end
	local equipped = Titles.find(raw.equipped)
	if equipped and clean.owned[equipped.id] then
		clean.equipped = equipped.id
	end
	return clean
end

local function savedIn(draft: any): Saved
	local saved = draft.titles
	if type(saved) ~= "table" or type(saved.owned) ~= "table" then
		saved = Titles.sanitize(saved)
		draft.titles = saved
	end
	return saved
end

-- Titles are kept for good, so a broken number must not unlock any.
local function amount(value: any): number
	if type(value) ~= "number" or value ~= value or value == math.huge then
		return 0
	end
	return value
end

local function unlock(owned: { [string]: boolean }, id: string, new: { string }?): { string }?
	if byId[id].retired then
		return new
	end
	owned[id] = true
	local list = new or {}
	table.insert(list, id)
	return list
end

local function climb(owned: { [string]: boolean }, value: number, ladder: { Rung }, new: { string }?): { string }?
	for _, rung in ladder do
		if value < rung.at then
			break
		end
		if not owned[rung.id] then
			new = unlock(owned, rung.id, new)
		end
	end
	return new
end

-- Runs on every dig. When nothing is new it only reads: no writes, no tables made.
function Titles.record(draft: any, facts: any, _now: number?, _random: any?): Result?
	if type(draft) ~= "table" then
		return nil
	end
	local owned = savedIn(draft).owned
	local new: { string }? = nil
	if not owned.NewDigger then
		new = unlock(owned, "NewDigger", new)
	end
	-- The swing's own depth counts too, in case bestDepth is written after this call.
	local depth = amount(draft.bestDepth)
	if type(facts) == "table" then
		depth = math.max(depth, amount(facts.depth))
	end
	new = climb(owned, depth, DEPTH, new)
	if draft.sawIsrael == true and not owned.JourneyComplete then
		new = unlock(owned, "JourneyComplete", new)
	end
	new = climb(owned, amount(draft.rebirths), REBIRTHS, new)
	return if new then { new = new } else nil
end

-- For sibling systems, inside their own update. True only when the title is newly added.
function Titles.grant(draft: any, titleId: any): boolean
	local title = Titles.find(titleId)
	if type(draft) ~= "table" or title == nil or title.retired then
		return false
	end
	local owned = savedIn(draft).owned
	if owned[title.id] then
		return false
	end
	owned[title.id] = true
	return true
end

function Titles.owns(profile: any, titleId: any): boolean
	local title = Titles.find(titleId)
	local saved = if type(profile) == "table" then profile.titles else nil
	return title ~= nil and type(saved) == "table" and type(saved.owned) == "table" and saved.owned[title.id] == true
end

-- True when the player now wears this title. False, and no change, when they do not own it.
function Titles.equip(draft: any, titleId: any): boolean
	local title = Titles.find(titleId)
	if title == nil or not Titles.owns(draft, title.id) then
		return false
	end
	draft.titles.equipped = title.id
	return true
end

function Titles.unequip(draft: any)
	if type(draft) == "table" and type(draft.titles) == "table" then
		draft.titles.equipped = nil
	end
end

local function worn(profile: any): Title?
	local saved = if type(profile) == "table" then profile.titles else nil
	local title = if type(saved) == "table" then Titles.find(saved.equipped) else nil
	return if title and Titles.owns(profile, title.id) then title else nil
end

-- The title line of the overhead billboard, or nil for no line. VIP is a separate line; see the doc.
function Titles.display(profile: any): Display?
	local title = worn(profile)
	if title == nil then
		return nil
	end
	return { text = title.name, rarity = title.rarity, color = Titles.COLORS[title.rarity] }
end

function Titles.view(profile: any, _now: number?): View
	local owned = {}
	for _, title in Titles.CATALOGUE do
		if Titles.owns(profile, title.id) then
			table.insert(owned, title.id)
		end
	end
	local title = worn(profile)
	return { equipped = if title then title.id else nil, owned = owned }
end

-- Client helper: turns the snapshot's view into rows for the Titles screen.
function Titles.menu(view: View?): { MenuRow }
	local rows: { MenuRow } = {}
	for _, title in Titles.CATALOGUE do
		local owned = view ~= nil and table.find(view.owned, title.id) ~= nil
		if owned or not title.retired then
			table.insert(rows, {
				id = title.id,
				name = title.name,
				rarity = title.rarity,
				color = Titles.COLORS[title.rarity],
				how = title.how,
				owned = owned,
				equipped = view ~= nil and view.equipped == title.id,
			})
		end
	end
	return rows
end

return Titles
