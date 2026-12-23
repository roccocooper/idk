--!strict
-- Rare finds while digging, kept in a small museum. Pure rules; see docs/Treasures.md.
local Treasures = {}

Treasures.FIELD = "treasures"
Treasures.ALL = "All"
Treasures.TITLE = "Archaeologist"

-- All waits are in seconds of digging, not swings. Tools swing every 0.14 to 0.62 s, so a per-swing
-- chance would give the best drill over four times as many finds as bare hands.
Treasures.MIN_GAP = 120
Treasures.PITY = 540
Treasures.CHANCE_PER_SECOND = 1 / 240
-- One swing never counts for more digging time than this, so standing still earns nothing.
Treasures.MAX_STEP = 2

Treasures.UNFOUND_BOOST = 5
-- Prizes are a number of units of the layer's own material, at its base sell value.
Treasures.DUPLICATE_UNITS = 15
Treasures.SET_UNITS = 150
Treasures.ALL_COINS = 150000

local MAX_COINS = 1e12
local MAX_COUNT = 1e6
local MAX_TIME = 1e11

export type Piece = { id: string, name: string, fact: string, weight: number }
export type Layer = { id: string, name: string, bottom: number, value: number, pieces: { Piece } }
export type State = { found: { [string]: number }, claimed: { [string]: boolean }, wait: number, last: number }

local function piece(id: string, name: string, weight: number, fact: string): Piece
	return { id = id, name = name, weight = weight, fact = fact }
end

-- Piece and layer ids are saved. Never rename or reuse one.
Treasures.Layers = {
	{
		id = "Topsoil", name = "Topsoil", bottom = 200, value = 8,
		pieces = {
			piece("PotteryPiece", "Painted Pottery Piece", 40, "Broken pottery helps archaeologists work out how old a place is."),
			piece("OilLamp", "Clay Oil Lamp", 30, "People filled little lamps like this with olive oil to light their homes."),
			piece("BronzeCoin", "Old Bronze Coin", 20, "Coins were once made by hand, so no two look exactly the same."),
			piece("GlassBottle", "Little Glass Bottle", 10, "People near the eastern Mediterranean were blowing glass about 2,000 years ago."),
		},
	},
	{
		id = "Clay", name = "Clay", bottom = 440, value = 15,
		pieces = {
			piece("StorageJar", "Storage Jar", 40, "Big clay jars were used to store food like grain and olive oil."),
			piece("CookingPot", "Cooking Pot", 30, "Families cooked their meals in clay pots over a fire."),
			piece("LoomWeight", "Loom Weight", 20, "Clay weights like this pulled the threads tight while people wove cloth."),
			piece("ClaySeal", "Clay Seal", 10, "A bit of clay pressed with a stamp kept a letter closed and showed who sent it."),
		},
	},
	{
		id = "Stone", name = "Stone", bottom = 720, value = 32,
		pieces = {
			piece("GrindingStone", "Grinding Stone", 40, "People crushed grain between two stones to make flour for bread."),
			piece("MosaicPieces", "Mosaic Pieces", 30, "Mosaic floors were made from lots of tiny colored stones, placed one by one."),
			piece("StoneWeight", "Stone Weight", 20, "Traders put stone weights on a scale to measure what they were selling."),
			piece("ColumnTop", "Carved Column Top", 10, "The carved stone at the top of a column is called a capital."),
		},
	},
	{
		id = "DeepRock", name = "Deep Rock", bottom = 1040, value = 64,
		pieces = {
			piece("FlintBlade", "Flint Blade", 40, "Before metal tools, people chipped a stone called flint to make sharp edges."),
			piece("BoneNeedle", "Bone Needle", 30, "People sewed with needles made of bone long before metal ones."),
			piece("ShellBeads", "Shell Beads", 20, "People have been making beads from shells for tens of thousands of years."),
			piece("ScrollJar", "Scroll Jar", 10, "Some of the Dead Sea Scrolls were found in clay jars inside dry caves."),
		},
	},
	{
		id = "MagmaCore", name = "Magma Core", bottom = 1320, value = 140,
		pieces = {
			piece("CopperChisel", "Copper Chisel", 40, "Copper was one of the first metals people learned to make tools from."),
			piece("MeltingPot", "Metalworker's Pot", 30, "Metal was melted in a strong clay pot called a crucible."),
			piece("PlowTip", "Iron Plow Tip", 20, "Farmers put an iron tip on a wooden plow to break up hard soil."),
			piece("BronzeMirror", "Bronze Mirror", 10, "Before glass mirrors, people polished bronze until they could see their faces."),
		},
	},
	{
		id = "Israel", name = "Israel", bottom = 1600, value = 320,
		pieces = {
			piece("OlivePress", "Olive Press Stone", 40, "Heavy stones crushed olives so people could press out the oil."),
			piece("JarHandle", "Stamped Jar Handle", 30, "Some potters pressed a stamp into a jar's handle before the clay was baked."),
			piece("CoinJug", "Jug of Coins", 20, "Long ago, people sometimes hid their savings in a jug and buried it."),
			piece("PotteryNote", "Pottery Note", 10, "People wrote notes and lists in ink on broken bits of pottery."),
		},
	},
} :: { Layer }

local layerById: { [string]: Layer } = {}
local pieceCount = 0
for _, layer in Treasures.Layers do
	layerById[layer.id] = layer
	pieceCount += #layer.pieces
end
Treasures.TOTAL = pieceCount

local function finite(value: any): number?
	if type(value) == "number" and value == value and math.abs(value) < math.huge then
		return value
	end
	return nil
end

function Treasures.default(): State
	return { found = {}, claimed = {}, wait = 0, last = 0 }
end

function Treasures.sanitize(raw: any, _profile: any?, _now: number?): State
	local state = Treasures.default()
	if type(raw) ~= "table" then
		return state
	end
	local found = if type(raw.found) == "table" then raw.found else {}
	local claimed = if type(raw.claimed) == "table" then raw.claimed else {}
	for _, layer in Treasures.Layers do
		for _, entry in layer.pieces do
			local count = found[entry.id]
			if type(count) == "number" and count >= 1 then
				state.found[entry.id] = math.min(math.floor(count), MAX_COUNT)
			end
		end
		if claimed[layer.id] == true then
			state.claimed[layer.id] = true
		end
	end
	if claimed[Treasures.ALL] == true then
		state.claimed[Treasures.ALL] = true
	end
	state.wait = math.clamp(finite(raw.wait) or 0, 0, Treasures.PITY)
	state.last = math.clamp(finite(raw.last) or 0, 0, MAX_TIME)
	return state
end

function Treasures.layerAt(depth: any): Layer?
	local at = finite(depth)
	if not at or at < 0 then
		return nil
	end
	for _, layer in Treasures.Layers do
		if at < layer.bottom then
			return layer
		end
	end
	return Treasures.Layers[#Treasures.Layers]
end

local function scaled(base: number, rebirths: any): number
	local count = math.max(0, math.floor(finite(rebirths) or 0))
	return math.min(math.round(base * (count + 1) ^ 1.65 / 10) * 10, MAX_COINS)
end

function Treasures.duplicateCoins(layerId: string, rebirths: any): number
	local layer = layerById[layerId]
	return if layer then scaled(layer.value * Treasures.DUPLICATE_UNITS, rebirths) else 0
end

-- Coins for a set id or "All", or nil when there is no such set.
function Treasures.prize(setId: any, rebirths: any): number?
	if setId == Treasures.ALL then
		return scaled(Treasures.ALL_COINS, rebirths)
	end
	local layer = if type(setId) == "string" then layerById[setId] else nil
	return if layer then scaled(layer.value * Treasures.SET_UNITS, rebirths) else nil
end

-- Adds coins up to the cap and returns how many really went in.
local function pay(draft: any, amount: number): number
	local before = math.clamp(finite(draft.coins) or 0, 0, MAX_COINS)
	draft.coins = math.min(before + amount, MAX_COINS)
	return draft.coins - before
end

local function countIn(state: State, layer: Layer): number
	local count = 0
	for _, entry in layer.pieces do
		if state.found[entry.id] then
			count += 1
		end
	end
	return count
end

local function countAll(state: State): number
	local count = 0
	for _, layer in Treasures.Layers do
		count += countIn(state, layer)
	end
	return count
end

local function complete(state: State, setId: string): boolean
	if setId == Treasures.ALL then
		return countAll(state) == Treasures.TOTAL
	end
	local layer = layerById[setId]
	return layer ~= nil and countIn(state, layer) == #layer.pieces
end

local function pick(state: State, layer: Layer, roll: number): Piece
	local function weightOf(entry: Piece): number
		return if state.found[entry.id] then entry.weight else entry.weight * Treasures.UNFOUND_BOOST
	end
	local total = 0
	for _, entry in layer.pieces do
		total += weightOf(entry)
	end
	local left = roll * total
	for _, entry in layer.pieces do
		left -= weightOf(entry)
		if left < 0 then
			return entry
		end
	end
	return layer.pieces[#layer.pieces]
end

-- Chance of a find after `wait` seconds of digging, for a swing that added `step` seconds.
function Treasures.chance(wait: number, step: number): number
	if wait >= Treasures.PITY then
		return 1
	elseif wait < Treasures.MIN_GAP or step <= 0 then
		return 0
	end
	return 1 - (1 - Treasures.CHANCE_PER_SECOND) ^ step
end

function Treasures.record(draft: any, facts: any, now: number, random: (() -> number)?): any?
	local swings = type(facts) == "table" and finite(facts.swings)
	local layer = if swings and swings >= 1 then Treasures.layerAt(facts.depth) else nil
	if not layer or not finite(now) then
		return nil
	end
	local state = Treasures.sanitize(draft[Treasures.FIELD])
	draft[Treasures.FIELD] = state

	-- `now` is in whole seconds, so fast tools add 0 on most swings and 1 on some.
	local step = math.clamp(now - state.last, 0, Treasures.MAX_STEP)
	state.last = now
	state.wait = math.min(state.wait + step, Treasures.PITY)

	local chance = Treasures.chance(state.wait, step)
	if not random or chance <= 0 or random() >= chance then
		return nil
	end

	local found = pick(state, layer, random())
	local count = math.min((state.found[found.id] or 0) + 1, MAX_COUNT)
	state.found[found.id] = count
	state.wait = 0
	local isNew = count == 1
	return {
		id = found.id,
		name = found.name,
		fact = found.fact,
		layer = layer.id,
		layerName = layer.name,
		isNew = isNew,
		count = count,
		coins = if isNew then 0 else pay(draft, Treasures.duplicateCoins(layer.id, draft.rebirths)),
		setFound = countIn(state, layer),
		setTotal = #layer.pieces,
		setDone = isNew and complete(state, layer.id),
		allDone = isNew and complete(state, Treasures.ALL),
	}
end

-- "ready", "claimed", "missing" (pieces still to find) or "unknown" (no such set).
function Treasures.claimStatus(profile: any, setId: any): string
	if type(setId) ~= "string" or (setId ~= Treasures.ALL and not layerById[setId]) then
		return "unknown"
	end
	local state = Treasures.sanitize(profile[Treasures.FIELD])
	if state.claimed[setId] then
		return "claimed"
	end
	return if complete(state, setId) then "ready" else "missing"
end

-- Checks, marks and pays. Call inside an update. Returns nil when nothing was paid.
function Treasures.claim(draft: any, setId: any): any?
	if Treasures.claimStatus(draft, setId) ~= "ready" then
		return nil
	end
	local state = Treasures.sanitize(draft[Treasures.FIELD])
	draft[Treasures.FIELD] = state
	state.claimed[setId] = true
	local layer = layerById[setId]
	return {
		set = setId,
		name = if layer then layer.name else "Whole Museum",
		coins = pay(draft, Treasures.prize(setId, draft.rebirths) or 0),
		title = if setId == Treasures.ALL then Treasures.TITLE else nil,
	}
end

-- Names and facts are not repeated here: the client reads them from Treasures.Layers.
function Treasures.view(profile: any, _now: number?): any
	local state = Treasures.sanitize(if type(profile) == "table" then profile[Treasures.FIELD] else nil)
	local ready = {}
	for _, layer in Treasures.Layers do
		if not state.claimed[layer.id] and complete(state, layer.id) then
			table.insert(ready, layer.id)
		end
	end
	if not state.claimed[Treasures.ALL] and complete(state, Treasures.ALL) then
		table.insert(ready, Treasures.ALL)
	end
	return {
		found = state.found,
		claimed = state.claimed,
		ready = ready,
		count = countAll(state),
		total = Treasures.TOTAL,
	}
end

return Treasures
