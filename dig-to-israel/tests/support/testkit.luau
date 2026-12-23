--!strict
-- Tiny test runner for the plain luau CLI, plus fakes for the deps in CONTRACT.md.
local TestKit = {}

local passed, failed = 0, 0

local function same(a: any, b: any): boolean
	if a == b then
		return true
	end
	if a ~= a and b ~= b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for key, value in a do
		if not same(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local function show(value: any): string
	if type(value) ~= "table" then
		return tostring(value)
	end
	local parts = {}
	for key, item in value do
		table.insert(parts, tostring(key) .. "=" .. show(item))
	end
	table.sort(parts)
	return "{" .. table.concat(parts, ", ") .. "}"
end

function TestKit.test(name: string, body: () -> ())
	local ok, problem = pcall(body)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. "\n     " .. tostring(problem))
	end
end

function TestKit.equal(actual: any, expected: any, note: string?)
	if not same(actual, expected) then
		error(`{note or "value"}: expected {show(expected)}, got {show(actual)}`, 2)
	end
end

function TestKit.truthy(value: any, note: string?)
	if not value then
		error(`{note or "value"}: expected truthy, got {show(value)}`, 2)
	end
end

function TestKit.falsy(value: any, note: string?)
	if value then
		error(`{note or "value"}: expected falsy, got {show(value)}`, 2)
	end
end

-- Call last in every spec. Errors on failure so the process exits non-zero.
function TestKit.finish(name: string)
	print(`{name}: {passed} passed, {failed} failed`)
	if failed > 0 then
		error(`{name} had failures`, 0)
	end
end

function TestKit.copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = TestKit.copy(item)
	end
	return out
end

-- Garbage every sanitize must survive.
TestKit.garbage = {
	false, true, 0, -1, 1.5, 0 / 0, math.huge, -math.huge, "", "x", {}, { 1, 2, 3 }, { [0] = "x" }, { a = { b = 1 } },
} :: { any }

-- A profile with the fields the DataStore note lists. Override what a test needs.
function TestKit.profile(overrides: { [string]: any }?): any
	local profile: any = {
		coins = 0, rebirths = 0, pickaxe = "Hands", backpack = "Pockets", bestDepth = 0, world = "Meadow",
		pet = nil, hat = nil, gearPack = nil, items = {}, boosts = {}, resources = {}, sawIsrael = false,
		settings = {}, passes = {}, receipts = {}, milestone = 0,
	}
	for key, value in overrides or {} do
		profile[key] = value
	end
	return profile
end

-- Fake game: update works on a deep copy and commits it, like the real DataService.
-- A mutator that errors commits nothing.
function TestKit.game()
	local game: any = { clock = 1_800_000_000, profiles = {}, toasts = {}, feedbacks = {}, saves = 0, updates = 0, saveResult = true }
	function game.player(name: string, profile: any): any
		local player = { Name = name, UserId = #name * 1000 + string.byte(name) }
		game.profiles[player] = profile
		return player
	end
	function game.deps(rules: any): any
		return {
			rules = rules,
			update = function(player: any, mutator: (any) -> ())
				local current = game.profiles[player]
				if not current then
					return
				end
				local draft = TestKit.copy(current)
				mutator(draft)
				game.profiles[player] = draft
				game.updates += 1
			end,
			read = function(player: any): any
				return game.profiles[player]
			end,
			save = function(_player: any): boolean
				game.saves += 1
				return game.saveResult
			end,
			toast = function(player: any, text: string)
				table.insert(game.toasts, { player = player, text = text })
			end,
			feedback = function(player: any, payload: any)
				table.insert(game.feedbacks, { player = player, payload = payload })
			end,
			now = function(): number
				return game.clock
			end,
		}
	end
	return game
end

return TestKit
