--!strict
-- One set of hooks for all the systems, so the game's own files need only a few new lines.
-- See README.md for where each call goes.
local Systems = {}

export type Part = { rules: any, service: any }

-- Titles joins last of the title systems, so it sees what the others hand out on join.
-- Trading ticks last, because its saves may yield.
local ORDER = {
	"Achievements", "Collection", "Treasures", "SeasonalEvents", "Titles", "Leaderboards", "Tutorial", "Trading",
}

-- `parts` maps a system name to its two required modules. Leave one out and that system is off.
-- `deps` is the table from CONTRACT.md without `rules`, plus the optional extras of each system.
function Systems.new(deps: any, parts: { [string]: Part }): any
	local hub = {}
	local rules: { [string]: any } = {}
	local services: { [string]: any } = {}
	local active: { string } = {}
	local reported: { [string]: boolean } = {}

	-- A fault in one system must never stop digging, selling or another system. Each is printed once.
	local function guard(name: string, step: string, job: (...any) -> ...any, ...: any): any
		local ok, answer = pcall(job, ...)
		if ok then
			return answer
		end
		if not reported[name .. step] then
			reported[name .. step] = true
			print(`{name}.{step} failed: {answer}`)
		end
		return nil
	end

	-- Adds or repairs every saved field. Call at the end of the game's own profile sanitize.
	function hub.sanitize(profile: any, now: number?): any
		for _, name in active do
			local system = rules[name]
			if system.FIELD then
				profile[system.FIELD] = system.sanitize(profile[system.FIELD], profile, now or deps.now())
			end
		end
		return profile
	end

	-- Call last inside an update the game already makes. Pass the answer to announce after the update.
	function hub.record(draft: any, facts: any): { [string]: any }?
		local now = deps.now()
		local results: { [string]: any }? = nil
		for _, name in active do
			local record = rules[name].record
			if record then
				local result = guard(name, "record", record, draft, facts, now, deps.random or math.random)
				if result ~= nil then
					local all: { [string]: any } = results or {}
					all[name] = result
					results = all
				end
			end
		end
		return results
	end

	function hub.announce(player: any, results: { [string]: any }?)
		if results then
			for _, name in active do
				if results[name] ~= nil then
					guard(name, "announce", services[name].announce, player, results[name])
				end
			end
		end
	end

	-- For changes that are not already inside one of the game's updates.
	function hub.report(player: any, facts: any)
		local results: any = nil
		deps.update(player, function(draft: any)
			results = hub.record(draft, facts)
		end)
		hub.announce(player, results)
	end

	-- The client-safe part of every system, by saved field name. Goes into the State snapshot.
	function hub.view(profile: any): { [string]: any }
		local now = deps.now()
		local views: { [string]: any } = {}
		for _, name in active do
			local system = rules[name]
			local view = system.view
			if name == "Trading" then
				view = system.status -- Trading.view is about one open trade, and goes out as feedback
			end
			if view then
				views[system.FIELD] = guard(name, "view", view, profile, now)
			end
		end
		return views
	end

	local function each(step: string, player: any?)
		for _, name in active do
			local job = services[name][step]
			if job then
				guard(name, step, job, player)
			end
		end
	end

	-- After the profile has loaded.
	function hub.join(player: any)
		each("join", player)
	end

	-- Before the last save and before the profile is released: trades hand their items back here.
	function hub.leave(player: any)
		each("leave", player)
	end

	-- About every 30 seconds. May yield.
	function hub.tick()
		each("tick")
	end

	-- True when the Action payload belonged to one of these systems. May yield.
	function hub.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" or type(payload.kind) ~= "string" then
			return false
		end
		for _, name in active do
			if guard(name, "handle", services[name].handle, player, payload) then
				return true
			end
		end
		return false
	end

	-- The running service of one system, for calls only it has, such as Leaderboards' board(id).
	function hub.service(name: string): any
		return services[name]
	end

	for _, name in ORDER do
		local part = parts[name]
		-- Without an adapter there is nowhere to send scores.
		if part and not (name == "Leaderboards" and not deps.board) then
			local own = table.clone(deps)
			own.rules = part.rules
			if parts.Titles then
				own.grantTitle = parts.Titles.rules.grant
			end
			if name == "Trading" then
				own.gained = function(player: any, items: any)
					hub.report(player, { items = items })
				end
			end
			rules[name] = part.rules
			services[name] = part.service.new(own)
			table.insert(active, name)
		end
	end

	return hub
end

return Systems
