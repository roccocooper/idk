--!strict
local TestKit = require("./support/testkit")
local Tutorial = require("../src/shared/Tutorial") :: any
local TutorialService = require("../src/server/TutorialService") :: any
local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local NOW = 1_800_000_000

local function setup(overrides: any?): (any, any, any, any)
	local game = TestKit.game()
	local player = game.player("Digger", TestKit.profile(overrides))
	local deps = game.deps(Tutorial)
	game.funnel = {}
	deps.funnel = function(_who: any, index: number, name: string)
		table.insert(game.funnel, index .. ":" .. name)
	end
	return game, player, TutorialService.new(deps), deps
end

-- Stands in for the game: change the draft, then record, then announce.
local function act(deps: any, service: any, player: any, change: (any) -> any)
	local result
	deps.update(player, function(draft: any)
		result = Tutorial.record(draft, change(draft), NOW)
	end)
	service.announce(player, result)
end

local function dig(deps: any, service: any, player: any)
	act(deps, service, player, function(draft)
		draft.resources.Dirt = (draft.resources.Dirt or 0) + 1
		return { swings = 1, resources = { Dirt = 1 }, depth = 4 }
	end)
end

local function sell(deps: any, service: any, player: any)
	act(deps, service, player, function(draft)
		local units = draft.resources.Dirt or 0
		draft.coins += units * 8
		draft.resources = {}
		return { sellCoins = units * 8, sellItems = units, sellFill = units / 8 }
	end)
end

local function buyShovel(deps: any, service: any, player: any)
	act(deps, service, player, function(draft)
		draft.coins -= 200
		draft.pickaxe = "Wood Shovel"
		return { boughtTool = "Wood Shovel" }
	end)
end

local function words(text: string): number
	local count = 0
	for _ in string.gmatch(text, "%S+") do
		count += 1
	end
	return count
end

test("a player who only follows the pointer finishes", function()
	local game, player, service, deps = setup()
	service.join(player)
	local actions, sales, last = 0, 0, nil :: any
	while actions < 100 do
		local view = Tutorial.view(game.profiles[player], NOW)
		if view.mode == "off" then
			break
		end
		truthy(words(view.text) <= 8, view.text)
		if view.step == 3 then
			if last and last.step == 3 then
				truthy(view.progress.have >= last.progress.have, "coins never go backwards")
			end
			truthy(view.progress.goal == 200 and view.bagsLeft >= 0)
		end
		last = view
		if view.pointer == "Pit" then
			dig(deps, service, player)
		elseif view.pointer == "SellPad" then
			sell(deps, service, player)
			sales += 1
		else
			equal(view.pointer, "Shopkeeper")
			buyShovel(deps, service, player)
		end
		actions += 1
	end
	-- 3 full bags are 192 coins, so the 4th trip needs one Dirt, not eight.
	equal({ sales, actions }, { 4, 25 + 4 + 1 })
	equal(game.profiles[player].coins, 60)
	equal(game.funnel, { "1:FillBag", "2:Sell", "3:BuyTool" })
	truthy(game.profiles[player].tutorial.paid)
end)

test("after one sale the guide shows the price gap and sends the player digging", function()
	local game, player, service, deps = setup()
	service.join(player)
	for _ = 1, 8 do
		dig(deps, service, player)
	end
	equal(Tutorial.view(game.profiles[player], NOW).pointer, "SellPad")
	sell(deps, service, player)
	local view = Tutorial.view(game.profiles[player], NOW)
	equal({ view.step, view.pointer, view.bagsLeft }, { 3, "Pit", 3 })
	equal(view.progress, { have = 64, goal = 200, unit = "coins" })
	equal(game.toasts[#game.toasts].text, "Nice sale! 64 of 200 coins for your Wood Shovel.")
end)

test("selling early counts for both steps, in funnel order", function()
	local game, player, service, deps = setup()
	service.join(player)
	dig(deps, service, player)
	sell(deps, service, player)
	equal(game.funnel, { "1:FillBag", "2:Sell" })
	equal(Tutorial.view(game.profiles[player], NOW).step, 3)
end)

test("an empty sale proves nothing", function()
	local game, player, service, deps = setup()
	service.join(player)
	sell(deps, service, player)
	for _, bad in { 0 / 0, -5, "9", {} } :: { any } do
		act(deps, service, player, function()
			return { sellCoins = bad, sellItems = bad, boughtTool = if bad == "9" then "" else bad }
		end)
	end
	equal(Tutorial.view(game.profiles[player], NOW).step, 1)
	equal(game.funnel, {})
end)

test("buying the tool first still teaches selling, then pays once", function()
	local game, player, service, deps = setup({ coins = 200 })
	service.join(player)
	buyShovel(deps, service, player)
	equal(Tutorial.view(game.profiles[player], NOW).step, 1)
	equal(game.funnel, {})
	equal(#game.toasts, 1)
	dig(deps, service, player)
	sell(deps, service, player)
	equal(game.funnel, { "1:FillBag", "2:Sell", "3:BuyTool" })
	equal(game.profiles[player].coins, 8 + 60)
	sell(deps, service, player)
	buyShovel(deps, service, player)
	equal(#game.funnel, 3)
	equal(game.profiles[player].coins, 68 - 200)
end)

test("a tool bought in the first update ever is not mistaken for an old save", function()
	local game, player, service, deps = setup({ coins = 200 })
	buyShovel(deps, service, player)
	equal(Tutorial.view(game.profiles[player], NOW).mode, "guide")
end)

test("spending the coins on a bag keeps the loop going", function()
	local game, player, service, deps = setup({ coins = 190 })
	service.join(player)
	dig(deps, service, player)
	sell(deps, service, player)
	act(deps, service, player, function(draft)
		draft.coins -= 180
		draft.backpack = "Pouch"
		return { boughtPack = "Pouch" }
	end)
	service.join(player)
	local view = Tutorial.view(game.profiles[player], NOW)
	equal({ view.mode, view.step, view.pointer, view.progress.have }, { "guide", 3, "Pit", 18 })
	game.profiles[player].resources = { Dirt = 15 }
	equal(Tutorial.view(game.profiles[player], NOW).pointer, "Pit")
	game.profiles[player].resources = { Dirt = 16 }
	equal(Tutorial.view(game.profiles[player], NOW).pointer, "SellPad")
end)

test("joining with a full bag goes straight to selling", function()
	local game, player, service = setup({ resources = { Dirt = 8 } })
	equal(Tutorial.view(game.profiles[player], NOW).step, 2)
	service.join(player)
	equal(game.funnel, { "1:FillBag" })
end)

test("losing the bag before selling points back at the pit", function()
	local game, player, service = setup({ resources = { Dirt = 8 } })
	service.join(player)
	game.profiles[player].resources = {}
	local view = Tutorial.view(game.profiles[player], NOW)
	equal({ view.step, view.pointer }, { 2, "Pit" })
end)

test("old saves that are past it never see it or get paid", function()
	for _, past in {
		{ rebirths = 1 }, { pickaxe = "Stone Shovel" }, { backpack = "Pouch" }, { bestDepth = 100 }, { sawIsrael = true },
	} :: { any } do
		local game, player, service, deps = setup(past)
		equal(Tutorial.view(game.profiles[player], NOW).mode, "off", "before join")
		service.join(player)
		dig(deps, service, player)
		sell(deps, service, player)
		equal(Tutorial.view(game.profiles[player], NOW).mode, "off")
		equal(game.profiles[player].coins, 8)
		equal({ #game.funnel, #game.toasts }, { 0, 0 })
	end
	for _, fresh in { { bestDepth = 99 }, { pickaxe = "hands", backpack = "pockets" }, { bestDepth = 0 / 0 } } :: { any } do
		equal(Tutorial.view(TestKit.profile(fresh), NOW).mode, "guide")
	end
end)

test("a rebirth halfway through ends the guide without a reward", function()
	local game, player, service, deps = setup()
	service.join(player)
	act(deps, service, player, function(draft)
		draft.rebirths = 1
		return { rebirthed = true }
	end)
	equal(game.profiles[player].tutorial.state, "exempt")
	equal(game.profiles[player].coins, 0)
end)

test("skip stops everything, and a second skip does no work", function()
	local game, player, service, deps = setup()
	service.join(player)
	truthy(service.handle(player, { kind = "skipTutorial" }))
	equal(Tutorial.view(game.profiles[player], NOW).mode, "off")
	local updates = game.updates
	truthy(service.handle(player, { kind = "skipTutorial" }))
	equal(game.updates, updates)
	dig(deps, service, player)
	sell(deps, service, player)
	buyShovel(deps, service, player)
	service.join(player)
	equal(#game.funnel, 0)
	equal(game.profiles[player].coins, 8 - 200)
	-- Replaying now gives tips, not a late reward.
	service.handle(player, { kind = "replayTutorial" })
	equal(Tutorial.view(game.profiles[player], NOW).mode, "tips")
	equal(game.profiles[player].coins, 8 - 200)
end)

test("a new player who skipped by accident picks up where they were", function()
	local game, player, service, deps = setup()
	service.join(player)
	dig(deps, service, player)
	sell(deps, service, player)
	service.handle(player, { kind = "skipTutorial" })
	service.handle(player, { kind = "replayTutorial" })
	local view = Tutorial.view(game.profiles[player], NOW)
	equal({ view.mode, view.step }, { "guide", 3 })
	equal(#game.funnel, 2)
	game.profiles[player].coins = 200
	buyShovel(deps, service, player)
	equal(#game.funnel, 3)
	equal(game.profiles[player].coins, 60)
end)

test("tips run on real actions, end by themselves and never pay", function()
	local game, player, service, deps = setup({ pickaxe = "Core Drill", backpack = "Core Hauler", coins = 5 })
	service.join(player)
	for _ = 1, 2 do
		service.handle(player, { kind = "replayTutorial" })
		local seen = {}
		for _, resources in { {}, { Dirt = 1500 }, { Dirt = 1 }, { Dirt = 1 } } :: { any } do
			game.profiles[player].resources = resources
			act(deps, service, player, function()
				return if resources.Dirt == 1 then { sellCoins = 8 } else {}
			end)
			local view = Tutorial.view(game.profiles[player], NOW)
			truthy(view.mode == "off" or words(view.text) <= 8)
			table.insert(seen, view.step or 0)
		end
		equal(seen, { 1, 2, 3, 0 })
	end
	equal(game.profiles[player].coins, 5)
	equal(#game.funnel, 0)
end)

test("tips close on skip and on rejoin", function()
	local game, player, service = setup({ rebirths = 2 })
	service.handle(player, { kind = "replayTutorial" })
	service.handle(player, { kind = "skipTutorial" })
	equal(Tutorial.view(game.profiles[player], NOW).mode, "off")
	service.handle(player, { kind = "replayTutorial" })
	service.join(player)
	equal(Tutorial.view(game.profiles[player], NOW).mode, "off")
	equal(game.profiles[player].tutorial.state, "exempt")
end)

test("replay during the guide changes nothing", function()
	local game, player, service = setup()
	service.join(player)
	local updates = game.updates
	service.handle(player, { kind = "replayTutorial" })
	equal(game.updates, updates)
	equal(Tutorial.view(game.profiles[player], NOW).mode, "guide")
end)

test("skip and replay trust the draft, not the earlier read", function()
	local finished = { state = "done", started = true, dig = true, sell = true, buy = true, paid = true, replay = 0 }
	for _, kind in { "skipTutorial", "replayTutorial" } do
		local game, player, _, deps = setup({ tutorial = TestKit.copy(finished) })
		local stale = if kind == "skipTutorial"
			then TestKit.profile()
			else TestKit.profile({ tutorial = { state = "skipped", started = true } })
		deps.read = function()
			return stale
		end
		TutorialService.new(deps).handle(player, { kind = kind })
		equal(game.profiles[player].tutorial.state, "done", kind)
		equal(game.profiles[player].coins, 0, kind)
	end
end)

test("a tool gained without a recorded purchase still finishes on join", function()
	local game, player, service, deps = setup()
	service.join(player)
	dig(deps, service, player)
	sell(deps, service, player)
	game.profiles[player].pickaxe = "Wood Shovel"
	service.join(player)
	service.join(player)
	equal(game.profiles[player].coins, 8 + 60)
	equal(#game.funnel, 3)
end)

test("the reward respects the coin cap", function()
	local draft = TestKit.profile({ coins = 1e12 - 5, pickaxe = "Wood Shovel", tutorial = { state = "active", started = true, sell = true } })
	truthy(Tutorial.record(draft, {}, NOW).finished)
	equal(draft.coins, 1e12)
end)

test("sanitize survives garbage and keeps what is known", function()
	for _, junk in TestKit.garbage do
		local clean = Tutorial.sanitize(junk)
		equal(clean, Tutorial.sanitize(clean))
		equal(clean.state, "active")
		equal(Tutorial.view(TestKit.profile({ tutorial = junk }), NOW).mode, "guide")
		equal(Tutorial.view(TestKit.profile({ tutorial = junk, rebirths = 3 }), NOW).mode, "off")
		equal(Tutorial.sanitize({ state = junk, dig = junk, paid = junk, replay = junk }).replay, 0)
		local broken = TestKit.profile({ resources = junk, coins = junk, bestDepth = junk, pickaxe = junk, backpack = junk })
		Tutorial.record(broken, junk, NOW)
		Tutorial.view(broken, NOW)
	end
	equal(Tutorial.sanitize({ state = "banana", paid = true }).state, "done")
	truthy(Tutorial.sanitize({ sell = true }).dig)
end)

test("bad payloads and missing profiles are harmless", function()
	local game, player, service, deps = setup()
	for _, junk in TestKit.garbage do
		falsy(service.handle(player, junk))
		falsy(service.handle(player, { kind = junk }))
		service.announce(player, junk)
	end
	service.announce(player, nil)
	game.profiles[player] = nil
	service.join(player)
	truthy(service.handle(player, { kind = "skipTutorial" }))
	truthy(service.handle(player, { kind = "replayTutorial" }))
	equal({ game.updates, #game.toasts }, { 0, 0 })
	falsy(deps.read(player))
end)

test("works without a funnel, and a broken funnel does not stop the toast", function()
	for _, funnel in { false, function() error("offline") end } :: { any } do
		local game, player, _, deps = setup({ resources = { Dirt = 8 } })
		deps.funnel = funnel or nil
		TutorialService.new(deps).join(player)
		equal(#game.toasts, 1)
	end
end)

TestKit.finish("Tutorial")
