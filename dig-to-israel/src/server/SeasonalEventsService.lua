--!strict
-- Server layer for SeasonalEvents. See docs/SeasonalEvents.md for wiring.
local SeasonalEventsService = {}
SeasonalEventsService.__index = SeasonalEventsService

function SeasonalEventsService.new(deps: any): any
	return setmetatable({ deps = deps, players = {} }, SeasonalEventsService)
end

-- Pays what finished events owe, and any title still waiting.
local function settle(self: any, player: any)
	local deps = self.deps
	local results: { any } = {}
	deps.update(player, function(draft: any)
		results = deps.rules.settle(draft, deps.now())
		if deps.grantTitle then
			deps.rules.grantTitles(draft, deps.grantTitle)
		end
	end)
	for _, result in results do
		deps.toast(player, `{result.name} is over. Here are your {result.coins} coins!`)
		deps.feedback(player, { kind = "eventEnded", event = result.event, steps = result.steps, coins = result.coins })
	end
end

function SeasonalEventsService:join(player: any)
	local deps = self.deps
	self.players[player] = true
	local profile = deps.read(player)
	if not profile then
		return
	end
	local now = deps.now()
	if deps.rules.isOwed(profile, now) or (deps.grantTitle and deps.rules.isTitleOwed(profile)) then
		settle(self, player)
	end
	local window = deps.rules.active(now)
	if window and deps.rules.view(profile, now).active.points == 0 then
		deps.toast(player, window.event.greeting)
	end
end

function SeasonalEventsService:leave(player: any)
	self.players[player] = nil
end

function SeasonalEventsService:tick()
	local deps = self.deps
	local now = deps.now()
	for player in table.clone(self.players) do
		local profile = deps.read(player)
		if profile and deps.rules.isOwed(profile, now) then
			settle(self, player)
		end
	end
end

function SeasonalEventsService:announce(player: any, result: any)
	if type(result) ~= "table" then
		return
	end
	if result.reached then
		self.deps.toast(player, `{result.name}: step {result.reached} reached! Your coins are ready.`)
		self.deps.feedback(player, { kind = "eventStep", event = result.event, step = result.reached })
	end
	if result.capped then
		self.deps.toast(player, `You found all of today's {result.points}. Nice digging!`)
	end
end

function SeasonalEventsService:handle(player: any, payload: any): boolean
	if type(payload) ~= "table" or payload.kind ~= "claimEventStep" then
		return false
	end
	local deps = self.deps
	-- Refused claims stop here, so spam cannot cause updates.
	local profile = deps.read(player)
	if not profile or not deps.rules.canClaim(profile, payload.step, deps.now()) then
		return true
	end
	local result: any = nil
	deps.update(player, function(draft: any)
		result = deps.rules.claim(draft, payload.step, deps.now())
		if result and deps.grantTitle then
			deps.rules.grantTitles(draft, deps.grantTitle)
		end
	end)
	if result then
		deps.toast(player, `{result.name}: +{result.coins} coins!`)
		deps.feedback(player, { kind = "eventClaim", event = result.event, step = result.step, coins = result.coins })
	end
	return true
end

return SeasonalEventsService
