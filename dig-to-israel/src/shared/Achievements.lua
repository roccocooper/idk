--!strict
-- Lifetime goals. Pure rules and data: see docs/Achievements.md.
local Achievements = {}

export type Tier = { goal: number, coins: number }
export type Track = {
	id: string,
	name: string,
	text: string, -- %s is the tier's goal
	keep: "sum" | "best",
	title: string?, -- granted with the final tier
	read: (facts: any) -> number, -- what this update adds (sum) or reached (best)
	proof: ((profile: any) -> number)?, -- what the rest of the profile proves on its own
	tiers: { Tier },
}
-- n: lifetime value. at[tier]: rebirths when that tier was reached, or PAID.
export type Progress = { n: number, at: { number } }
export type State = { tracks: { [string]: Progress } }
export type Reached = { track: string, tier: number, name: string, coins: number }

Achievements.FIELD = "achievements"

local FIELD = Achievements.FIELD
local PAID = -1
local MAX_VALUE = 1e15 -- far below 2^53, so adding whole numbers stays exact
local MAX_COINS = 1e12
local MAX_REBIRTHS = 1e6
local MAX_TIERS = 20
local GEMS = { Emerald = true, Diamond = true, ["Israel Crystal"] = true } :: { [string]: boolean }

-- A whole number in 0..max. Anything unusable is 0.
local function whole(value: any, max: number): number
	if type(value) ~= "number" or value ~= value or value <= 0 or value == math.huge then
		return 0
	end
	return math.min(math.floor(value), max)
end

local function counter(field: string): (any) -> number
	return function(facts: any): number
		return whole(facts[field], MAX_VALUE)
	end
end

local function mined(facts: any, only: string?): number
	if type(facts.resources) ~= "table" then
		return 0
	end
	local total = 0
	for name, count in facts.resources do
		if only == nil or name == only then
			total = math.min(total + whole(count, MAX_VALUE), MAX_VALUE)
		end
	end
	return total
end

local function tiers(...: { number }): { Tier }
	local list: { Tier } = {}
	for _, pair in { ... } do
		table.insert(list, { goal = pair[1], coins = pair[2] })
	end
	return list
end

-- Ids are saved: never rename or reuse one. Add new tiers only at the end of a track.
Achievements.TRACKS = {
	{
		id = "materials", name = "Ton of Dirt", text = "Dig up %s materials", keep = "sum", title = "TonOfDirt",
		read = function(facts: any): number
			return mined(facts)
		end,
		tiers = tiers({ 100, 100 }, { 1_000, 500 }, { 10_000, 3_000 }, { 50_000, 10_000 }, { 250_000, 40_000 }, { 1_000_000, 120_000 }),
	},
	{
		id = "sales", name = "Market Master", text = "Earn %s coins by selling", keep = "sum", title = "MarketMaster",
		read = counter("sellCoins"),
		tiers = tiers({ 1_000, 100 }, { 25_000, 1_000 }, { 500_000, 8_000 }, { 10_000_000, 40_000 }, { 250_000_000, 100_000 }, { 5_000_000_000, 200_000 }),
	},
	{
		id = "depth", name = "Deep Digger", text = "Dig %s studs deep", keep = "best", title = "DeepDigger",
		read = counter("depth"),
		proof = function(profile: any): number
			return whole(profile.bestDepth, MAX_VALUE)
		end,
		-- The last goal stops short of the 1600 floor, which the deepest voxel may not quite report.
		tiers = tiers({ 100, 50 }, { 200, 150 }, { 440, 600 }, { 720, 2_000 }, { 1_040, 8_000 }, { 1_320, 20_000 }, { 1_550, 50_000 }),
	},
	{
		id = "veins", name = "Vein Hunter", text = "Find %s shiny veins", keep = "sum", title = "VeinHunter",
		read = function(facts: any): number
			return if type(facts.vein) == "string" and facts.vein ~= "" then 1 else 0
		end,
		tiers = tiers({ 1, 100 }, { 10, 1_000 }, { 50, 5_000 }, { 150, 15_000 }, { 500, 60_000 }),
	},
	{
		id = "gems", name = "Gem Spotter", text = "Find %s Emerald, Diamond or Israel Crystal veins", keep = "sum",
		read = function(facts: any): number
			return if type(facts.vein) == "string" and GEMS[facts.vein] then 1 else 0
		end,
		tiers = tiers({ 1, 1_000 }, { 10, 8_000 }, { 50, 30_000 }, { 200, 100_000 }),
	},
	{
		id = "hatches", name = "Pet Friend", text = "Hatch %s eggs", keep = "sum", title = "PetFriend",
		read = counter("hatched"),
		tiers = tiers({ 1, 100 }, { 10, 750 }, { 50, 4_000 }, { 200, 15_000 }, { 750, 60_000 }),
	},
	{
		id = "merges", name = "Merge Master", text = "Merge %s times", keep = "sum", title = "MergeMaster",
		read = counter("merged"),
		tiers = tiers({ 1, 150 }, { 10, 1_000 }, { 40, 5_000 }, { 150, 20_000 }, { 400, 60_000 }),
	},
	{
		id = "crates", name = "Crate Cracker", text = "Open %s crates", keep = "sum", title = "CrateCracker",
		read = counter("crates"),
		tiers = tiers({ 1, 100 }, { 10, 750 }, { 50, 4_000 }, { 200, 15_000 }, { 600, 50_000 }),
	},
	{
		id = "quests", name = "Quest Hero", text = "Claim %s daily quests", keep = "sum", title = "QuestHero",
		read = counter("quests"),
		tiers = tiers({ 3, 200 }, { 15, 1_000 }, { 50, 4_000 }, { 150, 15_000 }, { 365, 50_000 }),
	},
	{
		id = "chests", name = "Chest Champ", text = "Claim %s weekly chests", keep = "sum",
		read = counter("chests"),
		tiers = tiers({ 1, 300 }, { 8, 2_000 }, { 25, 8_000 }, { 75, 30_000 }, { 150, 75_000 }),
	},
	{
		id = "rebirths", name = "Born to Dig", text = "Reach rebirth %s", keep = "best",
		read = function(_facts: any): number
			return 0 -- the profile holds the count itself
		end,
		proof = function(profile: any): number
			return whole(profile.rebirths, MAX_REBIRTHS)
		end,
		tiers = tiers({ 1, 250 }, { 3, 750 }, { 6, 2_000 }, { 10, 5_000 }, { 25, 10_000 }),
	},
	{
		id = "israel", name = "Welcome to Israel", text = "Reach Israel and dig up %s of its stones", keep = "sum",
		read = function(facts: any): number
			return mined(facts, "Israel")
		end,
		proof = function(profile: any): number
			return if profile.sawIsrael == true then 1 else 0
		end,
		tiers = tiers({ 1, 5_000 }, { 500, 10_000 }, { 5_000, 40_000 }, { 50_000, 150_000 }),
	},
} :: { Track }

local byId: { [string]: Track } = {}
for _, track in Achievements.TRACKS do
	byId[track.id] = track
end

function Achievements.find(id: any): Track?
	return if type(id) == "string" then byId[id] else nil
end

-- Coins for a tier that was reached at `rebirths`.
function Achievements.reward(track: Track, tier: number, rebirths: number): number
	local scaled = track.tiers[tier].coins * (whole(rebirths, MAX_REBIRTHS) + 1) ^ 1.65
	return math.min(math.round(scaled / 10) * 10, MAX_COINS)
end

local function reachedBy(track: Track, value: number): number
	local count = 0
	for index, tier in track.tiers do
		if value >= tier.goal then
			count = index
		end
	end
	return count
end

-- Progress whose tiers count as already paid.
local function settled(track: Track, value: number): Progress
	return { n = value, at = table.create(reachedBy(track, value), PAID) }
end

local function proven(track: Track, profile: any): number
	return if track.proof and type(profile) == "table" then track.proof(profile) else 0
end

function Achievements.default(): State
	return { tracks = {} }
end

-- With no usable save, starts from what the profile proves, marked as paid.
function Achievements.sanitize(raw: any, profile: any?, _now: number?): State
	local state = Achievements.default()
	local saved = if type(raw) == "table" and type(raw.tracks) == "table" then raw.tracks else nil
	for _, track in Achievements.TRACKS do
		local entry = if saved then saved[track.id] else nil
		local usable = type(entry) == "table"
		if not usable or type(entry.at) ~= "table" then
			-- When a save can't say whether a tier was paid, it counts as paid.
			local value = if usable then whole(entry.n, MAX_VALUE) else 0
			if saved == nil or entry ~= nil then
				value = math.max(value, proven(track, profile))
			end
			if value > 0 then
				state.tracks[track.id] = settled(track, value)
			end
			continue
		end
		local at: { number } = {}
		for index = 1, MAX_TIERS do -- keeps tiers a newer server may have added
			local stamp = entry.at[index]
			if stamp == nil then
				break
			end
			local valid = type(stamp) == "number" and stamp >= 0 and stamp <= MAX_REBIRTHS
			at[index] = if valid then math.floor(stamp) else PAID
		end
		local value = whole(entry.n, MAX_VALUE)
		if value == 0 and #at > 0 then
			value = track.tiers[math.min(#at, #track.tiers)].goal
		end
		if value > 0 then
			state.tracks[track.id] = { n = value, at = at }
		end
	end
	return state
end

-- Applies the facts and stamps newly reached tiers with today's rebirth count.
local function advance(state: State, draft: any, facts: any): { Reached }
	local news: { Reached } = {}
	local rebirths = whole(draft.rebirths, MAX_REBIRTHS)
	for _, track in Achievements.TRACKS do
		local progress = state.tracks[track.id] or { n = 0, at = {} }
		local gained = track.read(facts)
		local value = if track.keep == "sum" then math.min(progress.n + gained, MAX_VALUE) else math.max(progress.n, gained)
		progress.n = math.max(value, proven(track, draft))
		for tier = #progress.at + 1, reachedBy(track, progress.n) do
			progress.at[tier] = rebirths
			table.insert(news, {
				track = track.id, tier = tier, name = track.name, coins = Achievements.reward(track, tier, rebirths),
			})
		end
		if progress.n > 0 then
			state.tracks[track.id] = progress
		end
	end
	return news
end

-- Call inside an update the game already makes. Nil when no tier was reached.
function Achievements.record(draft: any, facts: any, _now: number?): { reached: { Reached } }?
	local state = Achievements.sanitize(draft[FIELD], draft)
	local news = advance(state, draft, if type(facts) == "table" then facts else {})
	draft[FIELD] = state
	return if #news > 0 then { reached = news } else nil
end

-- The stamp of a tier that can be claimed right now, else nil.
local function waiting(state: State, track: Track?, tier: any): number?
	if not track or type(tier) ~= "number" or track.tiers[tier] == nil then
		return nil
	end
	local progress = state.tracks[track.id]
	local stamp = if progress then progress.at[tier] else nil
	return if stamp ~= nil and stamp ~= PAID then stamp else nil
end

function Achievements.canClaim(profile: any, trackId: any, tier: any): boolean
	if type(tier) == "number" and tier ~= tier then
		return false
	end
	return waiting(Achievements.sanitize(profile[FIELD], profile), Achievements.find(trackId), tier) ~= nil
end

-- Check, mark and pay. Call inside an update. Nil when there is nothing to claim.
function Achievements.claim(draft: any, trackId: any, tier: any): { track: string, tier: number, name: string, coins: number, title: string? }?
	local state = Achievements.sanitize(draft[FIELD], draft)
	local track = Achievements.find(trackId)
	local stamp = waiting(state, track, tier)
	if not track or not stamp then
		return nil
	end
	state.tracks[track.id].at[tier] = PAID
	draft[FIELD] = state
	local coins = Achievements.reward(track, tier, stamp)
	draft.coins = math.min(whole(draft.coins, MAX_COINS) + coins, MAX_COINS)
	return {
		track = track.id, tier = tier, name = track.name, coins = coins,
		title = if tier == #track.tiers then track.title else nil,
	}
end

-- Titles whose final tier is claimed, for handing out any that were missed.
function Achievements.titles(profile: any): { string }
	local state = Achievements.sanitize(profile[FIELD], profile)
	local list: { string } = {}
	for _, track in Achievements.TRACKS do
		local progress = state.tracks[track.id]
		if track.title and progress and progress.at[#track.tiers] == PAID then
			table.insert(list, track.title)
		end
	end
	return list
end

-- { ready, tracks = { [id] = { n, tiers } } }: tiers[i] is the coins waiting, 0 once claimed.
-- Goals and texts are already on the client in TRACKS; untouched tracks are left out.
function Achievements.view(profile: any, _now: number?): any
	local state = Achievements.sanitize(profile[FIELD], profile)
	local ready = 0
	local shown: { [string]: any } = {}
	for _, track in Achievements.TRACKS do
		local progress = state.tracks[track.id]
		if progress then
			local coins: { number } = {}
			for tier = 1, math.min(#progress.at, #track.tiers) do
				local stamp = progress.at[tier]
				coins[tier] = if stamp == PAID then 0 else Achievements.reward(track, tier, stamp)
				ready += if stamp == PAID then 0 else 1
			end
			shown[track.id] = { n = progress.n, tiers = coins }
		end
	end
	return { ready = ready, tracks = shown }
end

return Achievements
