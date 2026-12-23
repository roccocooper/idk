--!strict
local TutorialService = {}

function TutorialService.new(deps: any): any
	local rules = deps.rules
	local service: any = {}

	-- Call after the update that produced the result has committed.
	function service.announce(player: any, result: any)
		if type(result) ~= "table" then
			return
		end
		for _, step in result.steps or {} do
			if deps.funnel then
				-- Analytics must never break the game.
				pcall(deps.funnel, player, step.index, step.name)
			end
			deps.feedback(player, { kind = "tutorialStep", step = step.index })
		end
		if result.finished then
			deps.feedback(player, { kind = "tutorialDone", coins = result.coins or 0 })
		end
		if result.text then
			deps.toast(player, result.text)
		end
	end

	function service.join(player: any)
		local result: any = nil
		deps.update(player, function(draft: any)
			result = rules.join(draft, deps.now())
		end)
		service.announce(player, result)
	end

	local function skip(player: any)
		local stopped, result = false, nil :: any
		deps.update(player, function(draft: any)
			stopped, result = rules.skip(draft, deps.now())
		end)
		service.announce(player, result)
		if stopped then
			deps.toast(player, "Guide off. Find it again in Settings!")
		end
	end

	local function replay(player: any)
		local mode, result = nil :: string?, nil :: any
		deps.update(player, function(draft: any)
			mode, result = rules.replay(draft, deps.now())
		end)
		service.announce(player, result)
		if mode == "guide" then
			deps.toast(player, "Welcome back! Let's keep going.")
		elseif mode == "tips" then
			deps.toast(player, "Here come the tips!")
		end
	end

	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" then
			return false
		end
		if payload.kind == "skipTutorial" then
			-- Skip the update (and its State push) when there is nothing to stop.
			local profile = deps.read(player)
			if profile and rules.view(profile, deps.now()).mode ~= "off" then
				skip(player)
			end
			return true
		elseif payload.kind == "replayTutorial" then
			local profile = deps.read(player)
			if profile and rules.view(profile, deps.now()).mode == "off" then
				replay(player)
			end
			return true
		end
		return false
	end

	return service
end

return TutorialService
