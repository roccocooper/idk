--!strict
-- Server layer for SeasonalEvents. See docs/SeasonalEvents.md for wiring.
local SeasonalEventsService = {}

-- Optional extra dep: grantTitle(draft, titleId), called inside our own updates.
function SeasonalEventsService.new(deps: any): any
	local rules = deps.rules
	local grantTitle: ((draft: any, titleId: string) -> ())? = deps.grantTitle
	local service = {}
	local players: { [any]: boolean } = {}

	-- Pays what finished events owe, and any title still waiting.
	local function settle(player: any)
		local results: { any } = {}
		deps.update(player, function(draft: any)
			results = rules.settle(draft, deps.now())
			if grantTitle then
				rules.grantTitles(draft, grantTitle)
			end
		end)
		for _, result in results do
			deps.toast(player, `{result.name} is over. Here are your {result.coins} coins!`)
			deps.feedback(player, { kind = "eventEnded", event = result.event, steps = result.steps, coins = result.coins })
		end
	end

	function service.join(player: any)
		players[player] = true
		local profile = deps.read(player)
		if not profile then
			return
		end
		local now = deps.now()
		if rules.isOwed(profile, now) or (grantTitle and rules.isTitleOwed(profile)) then
			settle(player)
		end
		local window = rules.active(now)
		if window and rules.view(profile, now).active.points == 0 then
			deps.toast(player, window.event.greeting)
		end
	end

	function service.leave(player: any)
		players[player] = nil
	end

	function service.tick()
		local now = deps.now()
		for player in table.clone(players) do
			local profile = deps.read(player)
			if profile and rules.isOwed(profile, now) then
				settle(player)
			end
		end
	end

	function service.announce(player: any, result: any)
		if type(result) ~= "table" then
			return
		end
		if result.reached then
			deps.toast(player, `{result.name}: step {result.reached} reached! Your coins are ready.`)
			deps.feedback(player, { kind = "eventStep", event = result.event, step = result.reached })
		end
		if result.capped then
			deps.toast(player, `You found all of today's {result.points}. Nice digging!`)
		end
	end

	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" or payload.kind ~= "claimEventStep" then
			return false
		end
		-- Refused claims stop here, so spam cannot cause updates.
		local profile = deps.read(player)
		if not profile or not rules.canClaim(profile, payload.step, deps.now()) then
			return true
		end
		local result: any = nil
		deps.update(player, function(draft: any)
			result = rules.claim(draft, payload.step, deps.now())
			if result and grantTitle then
				rules.grantTitles(draft, grantTitle)
			end
		end)
		if result then
			deps.toast(player, `{result.name}: +{result.coins} coins!`)
			deps.feedback(player, { kind = "eventClaim", event = result.event, step = result.step, coins = result.coins })
		end
		return true
	end

	return service
end

return SeasonalEventsService
