--!strict
-- First-session guide: fill the bag, sell it, buy the first tool.
local Tutorial = {}

Tutorial.FIELD = "tutorial"
Tutorial.GUIDE = "Shopkeeper"
Tutorial.REWARD = 60
Tutorial.PAST_DEPTH = 100
Tutorial.TOOL = { name = "Wood Shovel", price = 200 }
Tutorial.STEPS = { "FillBag", "Sell", "BuyTool" }

local COIN_CAP = 1e12

-- Ids are compared in lower case without spaces, because the exact id strings are not in the notes.
local STARTER_TOOL = "hands"
local STARTER_PACK = "pockets"
local SLOTS: { [string]: number } = {
	pockets = 8, pouch = 16, satchel = 36, rucksack = 70, cratepack = 140,
	hauler = 280, minecart = 520, orewagon = 900, corehauler = 1500,
}
local DIRT_VALUE = 8
local VALUES: { [string]: number } = { Dirt = 8, Clay = 15, Stone = 32, DeepRock = 64, Magma = 140, Israel = 320 }

local STATES = { active = true, done = true, skipped = true, exempt = true }

local function number(value: any): number
	if type(value) ~= "number" or value ~= value or value <= 0 or value == math.huge then
		return 0
	end
	return value
end

local function id(value: any, fallback: string): string
	if type(value) ~= "string" or value == "" then
		return fallback
	end
	return (string.gsub(string.lower(value), "[%s_%-]", ""))
end

local function hasBetterTool(profile: any): boolean
	return id(profile.pickaxe, STARTER_TOOL) ~= STARTER_TOOL
end

-- An unknown bag counts as the smallest one: "go sell" too early still works, too late looks stuck.
local function slots(profile: any): number
	return SLOTS[id(profile.backpack, STARTER_PACK)] or SLOTS[STARTER_PACK]
end

local function bag(profile: any): (number, number)
	local count, worth = 0, 0
	if type(profile.resources) == "table" then
		for name, amount in profile.resources do
			local units = number(amount)
			count += units
			worth += units * (VALUES[name] or 0)
		end
	end
	return count, worth
end

local function sold(facts: any): boolean
	return number(facts.sellCoins) > 0 or number(facts.sellItems) > 0
end

local function bought(value: any): boolean
	return type(value) == "string" and value ~= ""
end

-- Something bought in this very update says nothing about where the player was before it.
local function isPast(profile: any, facts: any): boolean
	return number(profile.rebirths) >= 1
		or profile.sawIsrael == true
		or number(profile.bestDepth) >= Tutorial.PAST_DEPTH
		or (hasBetterTool(profile) and not bought(facts.boughtTool))
		or (id(profile.backpack, STARTER_PACK) ~= STARTER_PACK and not bought(facts.boughtPack))
end

-- Finished steps counted from the first one, without gaps.
local function finishedSteps(state: any): number
	if not state.dig then
		return 0
	elseif not state.sell then
		return 1
	end
	return if state.buy then 3 else 2
end

function Tutorial.default(): any
	-- started: false until this save has been checked for being past the guide.
	return { state = "active", started = false, dig = false, sell = false, buy = false, paid = false, replay = 0 }
end

function Tutorial.sanitize(raw: any, _profile: any?, _now: number?): any
	local state = Tutorial.default()
	if type(raw) ~= "table" then
		return state
	end
	if type(raw.state) == "string" and STATES[raw.state] then
		state.state = raw.state
	end
	state.started = raw.started == true
	state.sell = raw.sell == true
	state.dig = raw.dig == true or state.sell
	state.buy = raw.buy == true
	state.paid = raw.paid == true
	if state.paid then
		state.state = "done"
	end
	if state.state ~= "active" and (raw.replay == 1 or raw.replay == 2 or raw.replay == 3) then
		state.replay = raw.replay
	end
	return state
end

-- Moves the guide forward. Returns true at the moment all three steps are done.
local function advance(state: any, profile: any, facts: any): boolean
	if not state.started then
		state.started = true
		local untouched = not (state.dig or state.buy)
		if state.state == "active" and untouched and isPast(profile, facts) then
			state.state = "exempt"
		end
	end
	if state.state ~= "active" then
		return false
	end
	if number(profile.rebirths) >= 1 then
		state.state = "exempt"
		return false
	end
	if sold(facts) then
		state.dig, state.sell = true, true
	elseif (bag(profile)) >= slots(profile) then
		state.dig = true
	end
	if bought(facts.boughtTool) or hasBetterTool(profile) then
		state.buy = true
	end
	if finishedSteps(state) == 3 then
		state.state = "done"
		return true
	end
	return false
end

-- Tips for a player who already knows the game. The last one also closes on a sale,
-- so somebody with the best tool is not left with a tip that never ends.
local function advanceTips(state: any, profile: any, facts: any): boolean
	if state.replay == 3 then
		if sold(facts) or bought(facts.boughtTool) or bought(facts.boughtPack) then
			state.replay = 0
			return true
		end
	elseif sold(facts) then
		state.replay = 3
	elseif state.replay == 1 and (bag(profile)) >= slots(profile) then
		state.replay = 2
	end
	return false
end

local function coins(profile: any): number
	return math.floor(math.min(COIN_CAP, number(profile.coins)))
end

local function stepText(state: any, profile: any, step: number): string
	if step == 0 then
		return "New tool already? Great! Now fill your bag."
	elseif step == 1 then
		return "Bag full! Time to sell."
	end
	local have = coins(profile)
	if have >= Tutorial.TOOL.price then
		return `Nice sale! You can buy the {Tutorial.TOOL.name} now!`
	end
	return `Nice sale! {have} of {Tutorial.TOOL.price} coins for your {Tutorial.TOOL.name}.`
end

-- Call last inside the update, after the game's own changes to the draft.
function Tutorial.record(draft: any, facts: any, _now: number, _random: any?): any?
	local known: any = if type(facts) == "table" then facts else {}
	local state = Tutorial.sanitize(draft[Tutorial.FIELD])
	draft[Tutorial.FIELD] = state

	if state.replay > 0 then
		return if advanceTips(state, draft, known) then { text = "That's all the tips. Happy digging!" } else nil
	end

	local before, hadTool = finishedSteps(state), state.buy
	local finished = advance(state, draft, known)
	if state.state ~= "active" and not finished then
		return nil
	end

	local after = finishedSteps(state)
	local result: any = { steps = {} }
	for step = before + 1, after do
		table.insert(result.steps, { index = step, name = Tutorial.STEPS[step] })
	end
	if finished then
		if not state.paid then
			state.paid = true
			draft.coins = math.min(COIN_CAP, number(draft.coins) + Tutorial.REWARD)
			result.coins = Tutorial.REWARD
		end
		result.finished = true
		result.text = `You did it! Here are {Tutorial.REWARD} coins. Happy digging!`
		return result
	end
	if after > before then
		result.text = stepText(state, draft, after)
		return result
	elseif state.buy and not hadTool then
		result.text = if after == 0 then stepText(state, draft, 0) else "New tool already? Great! Now sell your loot."
		return result
	end
	return nil
end

-- Tips never pop up on join, so a half-finished replay is closed first.
function Tutorial.join(draft: any, now: number): any?
	local state = Tutorial.sanitize(draft[Tutorial.FIELD])
	state.replay = 0
	draft[Tutorial.FIELD] = state
	return Tutorial.record(draft, {}, now)
end

-- Returns whether anything was switched off, and a record result if the guide turned out to be finished.
function Tutorial.skip(draft: any, now: number): (boolean, any?)
	local state = Tutorial.sanitize(draft[Tutorial.FIELD])
	draft[Tutorial.FIELD] = state
	if state.replay > 0 then
		state.replay = 0
		return true, nil
	end
	local result = Tutorial.record(draft, {}, now)
	state = draft[Tutorial.FIELD]
	if state.state ~= "active" then
		return false, result
	end
	state.state = "skipped"
	return true, result
end

-- "guide" picks a skipped guide up again, "tips" starts the tips, nil means one of them is already on.
function Tutorial.replay(draft: any, now: number): (string?, any?)
	local state = Tutorial.sanitize(draft[Tutorial.FIELD])
	draft[Tutorial.FIELD] = state
	if state.replay > 0 then
		return nil, nil
	end
	if state.state == "skipped" and not isPast(draft, {}) then
		state.state = "active"
		return "guide", Tutorial.record(draft, {}, now)
	end
	local result = Tutorial.record(draft, {}, now)
	state = draft[Tutorial.FIELD]
	if state.state == "active" then
		return nil, result
	end
	state.replay = 1
	advanceTips(state, draft, {})
	return "tips", result
end

local function objective(profile: any, step: number): (string, string, string)
	local held, worth = bag(profile)
	if step == 1 then
		return "Dig until your bag is full!", "Pit", "Hi, new digger! Fill that bag and come back."
	elseif step == 2 then
		if held <= 0 then
			return "Dig some dirt, then sell it!", "Pit", "Your bag is empty. Grab some dirt first!"
		end
		return "Sell your loot at the sell pad!", "SellPad", "Wow, a full bag! Let's turn it into coins."
	end
	local tool = Tutorial.TOOL
	local have = coins(profile)
	if have >= tool.price then
		return `Buy the {tool.name} from the shopkeeper!`, "Shopkeeper", "You have enough coins! Come and see me."
	elseif held >= slots(profile) or have + worth >= tool.price then
		return `Sell again for your {tool.name}!`, "SellPad", "That bag looks great. Sell it!"
	end
	return `Dig more to earn your {tool.name}!`, "Pit", "Every bag gets you closer. Keep digging!"
end

local TIPS = {
	{ text = "Dig until your bag is full!", pointer = "Pit", say = "Deeper layers are worth more coins." },
	{ text = "Sell your loot at the sell pad!", pointer = "SellPad", say = "A full bag is ready to sell." },
	{ text = "Buy better tools from the shopkeeper!", pointer = "Shopkeeper", say = "Better tools dig wider and faster." },
}

function Tutorial.view(profile: any, _now: number): any
	local state = Tutorial.sanitize(profile[Tutorial.FIELD])
	if state.replay > 0 then
		local tip = TIPS[state.replay]
		return {
			mode = "tips", step = state.replay, steps = #TIPS, name = Tutorial.STEPS[state.replay],
			text = tip.text, pointer = tip.pointer, say = tip.say, guide = Tutorial.GUIDE,
		}
	end
	-- Works on a copy, so a bag that was already full never shows "keep digging".
	advance(state, profile, {})
	if state.state ~= "active" then
		return { mode = "off" }
	end
	local step = finishedSteps(state) + 1
	local text, pointer, say = objective(profile, step)
	local view: any = {
		mode = "guide", step = step, steps = #Tutorial.STEPS, name = Tutorial.STEPS[step],
		text = text, pointer = pointer, say = say, guide = Tutorial.GUIDE,
	}
	if step == 3 then
		local price, have = Tutorial.TOOL.price, coins(profile)
		view.progress = { have = math.min(have, price), goal = price, unit = "coins" }
		view.bagsLeft = math.max(0, math.ceil((price - have) / (slots(profile) * DIRT_VALUE)))
	else
		local goal = slots(profile)
		view.progress = { have = math.min(math.floor((bag(profile))), goal), goal = goal, unit = "items" }
	end
	return view
end

return Tutorial
