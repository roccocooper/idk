--!strict
-- Server layer for trading: owns the sessions, and is the only code that moves items between two profiles.
local TradingService = {}

local REQUEST_LIMIT, REQUEST_WINDOW = 5, 60
local REQUEST_GAP = 3
local ACTION_LIMIT, ACTION_WINDOW = 25, 5
local DECLINE_SECONDS = 60

-- Extra deps:
--   canTrade(player) -> boolean   true only when this session's saves really reach the cloud.
--                                 and Roblox lets them trade (docs/Trading.md). Must not yield.
--                                 Without it nobody can trade.
--   tradable(itemKey, profile) -> boolean   optional veto, for items that came from Robux
--   gained(player, items)         optional, called after a trade. Must not yield
function TradingService.new(deps: any): any
	local rules = deps.rules
	local service = {}

	local online: { [number]: any } = {}
	local limits: { [number]: any } = {}
	local sessions: { [string]: any } = {}
	local busy: { [number]: string } = {} -- the trade a player is in, or the request they sent
	local settling: { [string]: any } = {}
	local serial = 0

	local function tradable(key: string, profile: any): boolean
		if not deps.tradable then
			return true
		end
		local ok, answer = pcall(deps.tradable, key, profile)
		return ok and answer == true
	end

	local function saves(player: any): boolean
		if not player or not deps.canTrade then
			return false
		end
		local ok, answer = pcall(deps.canTrade, player)
		return ok and answer == true and deps.read(player) ~= nil
	end

	local function unable(player: any): string?
		if not saves(player) then
			return "noSave"
		end
		return if rules.backlogged(deps.read(player)) then "backlog" else nil
	end

	-- What the profile says afterwards is the only proof that an update went through.
	local function change(player: any, mutator: (any) -> ())
		if player then
			local ok, problem = pcall(deps.update, player, mutator)
			if not ok then
				print("Trading update failed: " .. tostring(problem))
			end
		end
	end

	local function stateOf(player: any, id: string): string?
		local profile = if player then deps.read(player) else nil
		return if profile then rules.stateOf(profile, id) else nil
	end

	local function save(player: any): boolean
		local ok, saved = pcall(deps.save, player)
		return ok and saved == true
	end

	local function say(player: any, reason: string)
		if player and rules.TEXT[reason] then
			deps.toast(player, rules.TEXT[reason])
		end
	end

	local function push(session: any)
		for _, userId in session.players do
			if online[userId] then
				deps.feedback(online[userId], { kind = "trade", trade = rules.view(session, userId) })
			end
		end
	end

	local function forget(session: any)
		sessions[session.id] = nil
		for _, userId in session.players do
			if busy[userId] == session.id then
				busy[userId] = nil
			end
		end
	end

	-- Ends a session that didn't go through, and gives back anything it was holding.
	local function endSession(session: any, reason: string, quiet: number?)
		local asked = session.phase == "request"
		if not rules.close(session, reason) then
			return
		end
		forget(session)
		for side, userId in session.players do
			local player = online[userId]
			if stateOf(player, session.id) == "held" then
				change(player, function(draft: any)
					rules.decide(draft, session.id, false)
				end)
			end
			-- An unanswered request ends without a word for the player who ignored it.
			if userId ~= quiet and not (asked and side == 2) then
				say(player, reason)
			end
		end
		push(session)
	end

	-- Saves both halves and marks each receipt once the other half is in the cloud. Yields.
	local function settle(id: string)
		local job = settling[id]
		if not job or job.running then
			return
		end
		job.running = true
		for side, userId in job.players do
			local player = online[userId]
			if player and not job.saved[side] and stateOf(player, id) == "done" and save(player) then
				job.saved[side] = true
				change(online[job.players[3 - side]], function(draft: any)
					rules.settle(draft, id)
				end)
			end
		end
		job.running = false
		-- If someone left, the pair is checked again the next time they meet.
		if (job.saved[1] and job.saved[2]) or not (online[job.players[1]] and online[job.players[2]]) then
			settling[id] = nil
		end
	end

	-- Clears up old trades between two players who are both here. Never yields.
	local function reconcile(player: any, other: any)
		-- A fallback profile is missing its receipts, which would look like "never happened".
		if not saves(player) or not saves(other) then
			return
		end
		for _, pair in { { player, other }, { other, player } } do
			local mine, theirs = pair[1], pair[2]
			local saved = rules.sanitize(deps.read(mine)[rules.FIELD])
			for _, hold in saved.open do
				if hold.with == theirs.UserId and hold.state == "held" and not sessions[hold.id] then
					local answer = stateOf(theirs, hold.id)
					change(mine, function(draft: any)
						rules.decide(draft, hold.id, answer == "done" or answer == "due")
					end)
					say(mine, if stateOf(mine, hold.id) == "due" or stateOf(mine, hold.id) == "back" then "owed" else "delivered")
				end
			end
		end
		for _, receipt in rules.sanitize(deps.read(player)[rules.FIELD]).done do
			if receipt.with == other.UserId and not settling[receipt.id] and stateOf(other, receipt.id) == "done" then
				local theirs = rules.sanitize(deps.read(other)[rules.FIELD])
				local settled = receipt.settled
				for _, copy in theirs.done do
					if copy.id == receipt.id then
						settled = settled and copy.settled
					end
				end
				if not settled then
					settling[receipt.id] =
						{ players = { player.UserId, other.UserId }, saved = { false, false }, running = false }
				end
			end
		end
	end

	local function deliver(player: any)
		local profile = deps.read(player)
		if not profile or not saves(player) then
			return
		end
		for _, hold in rules.sanitize(profile[rules.FIELD]).open do
			if hold.state ~= "held" then
				local cleared = 0
				change(player, function(draft: any)
					cleared = rules.deliver(draft)
				end)
				if cleared > 0 then
					say(player, "delivered")
				end
				return
			end
		end
	end

	-- Hold both sides, save both, then pay both back to back. docs/Trading.md explains the order.
	local function execute(session: any)
		local id = session.id
		local ids = session.players
		local a, b = online[ids[1]], online[ids[2]]
		for side, player in { a, b } do
			local problem = unable(player)
				or rules.check(deps.read(player), session.offers[side], session.offers[3 - side], tradable)
			if problem then
				rules.reopen(session, deps.now())
				say(player, problem)
				say(if side == 1 then b else a, "partner")
				push(session)
				return
			end
		end
		local now = deps.now()
		for side, player in { a, b } do
			local receipt = rules.receipt(session, side, now)
			change(player, function(draft: any)
				rules.hold(draft, receipt, tradable)
			end)
			if stateOf(player, id) ~= "held" then
				endSession(session, "failed")
				return
			end
		end
		push(session)

		local saved = save(a) and save(b)
		if session.phase ~= "saving" then
			return -- cancelled, timed out or left while saving; endSession gave the items back
		elseif not saved then
			endSession(session, "save")
			return
		end

		-- From here to forget() nothing yields.
		local ready = online[ids[1]] == a and online[ids[2]] == b and saves(a) and saves(b)
		if not ready or stateOf(a, id) ~= "held" or stateOf(b, id) ~= "held" then
			endSession(session, "failed")
			return
		elseif not rules.hasRoom(deps.read(a), id) or not rules.hasRoom(deps.read(b), id) then
			endSession(session, "full")
			return
		end
		local function commit(draft: any)
			rules.commit(draft, id)
		end
		change(a, commit)
		if stateOf(a, id) == "done" then
			change(b, commit)
		end
		if stateOf(b, id) ~= "done" then
			if stateOf(a, id) == "done" then
				change(a, function(draft: any)
					rules.revert(draft, id)
				end)
			end
			if stateOf(a, id) == "done" then
				-- The undo failed too. Leave the other half held: reconcile() finishes it from a's receipt.
				rules.close(session, "waiting")
				forget(session)
				say(b, "waiting")
				push(session)
			else
				endSession(session, "failed")
			end
			return
		end
		rules.close(session, "done")
		forget(session)
		settling[id] = { players = { ids[1], ids[2] }, saved = { false, false }, running = false }

		for side, player in { a, b } do
			local got = session.offers[3 - side]
			if deps.gained and next(got) ~= nil then
				-- The trade has already gone through, so nothing here may stop it.
				pcall(deps.gained, player, table.clone(got))
			end
			deps.toast(player, "Trade complete! Enjoy your new items!")
		end
		push(session)
		settle(id)
	end

	local function request(player: any, target: any)
		local userId, now = player.UserId, deps.now()
		local limit = limits[userId]
		local other = if type(target) == "number" and target == target then online[target] else nil
		if not other or other == player then
			return
		elseif busy[userId] then
			say(player, "inTrade")
			return
		end
		local problem = unable(player)
		if problem then
			say(player, problem)
			return
		end
		local snoozed = limits[target].snoozed[userId]
		if now < limit.nextRequest or (snoozed and now < snoozed) then
			say(player, "tooSoon")
			return
		elseif not rules.allow(limit.requests, now, REQUEST_LIMIT, REQUEST_WINDOW) then
			say(player, "tooSoon")
			return
		end
		limit.nextRequest = now + REQUEST_GAP
		local current = if busy[target] then sessions[busy[target]] else nil
		if unable(other) then
			say(player, "partner")
		elseif rules.status(deps.read(other)).requestsOff then
			say(player, "blocked")
		elseif current and current.phase ~= "request" then
			say(player, "busy")
		else
			serial += 1
			-- Unique across servers: one player can't start two trades in the same second in two places.
			local session = rules.new(`{now}-{userId}-{target}-{serial}`, userId, target, now)
			sessions[session.id] = session
			busy[userId] = session.id
			deps.toast(other, `{player.Name} wants to trade with you!`)
			push(session)
		end
	end

	local function accept(player: any, session: any, rev: any): string?
		local from = session.players[1]
		if player.UserId ~= session.players[2] then
			return "failed"
		end
		local mine = if busy[player.UserId] then sessions[busy[player.UserId]] else nil
		if mine and mine.phase ~= "request" then
			return "inTrade"
		end
		local problem = unable(player) or (if unable(online[from]) then "partner" else nil)
			or rules.accept(session, player.UserId, rev, deps.now())
		if problem then
			return problem
		end
		busy[player.UserId] = session.id
		for _, other in table.clone(sessions) do
			if other ~= session and other.phase == "request" then
				if rules.sideOf(other, player.UserId) or rules.sideOf(other, from) then
					endSession(other, "busy", player.UserId)
				end
			end
		end
		return nil
	end

	local function act(player: any, session: any, payload: any): string?
		local userId, now, op = player.UserId, deps.now(), payload.op
		local side = rules.sideOf(session, userId)
		if op == "accept" then
			return accept(player, session, payload.rev)
		elseif op == "offer" then
			local offer = rules.cleanOffer(payload.items)
			local profile = deps.read(player)
			if not offer then
				return "untradable"
			end
			local problem = if profile then rules.check(profile, offer, {}, tradable) else "noSave"
			return problem or rules.offer(session, userId, payload.rev, offer, now)
		elseif op == "lock" then
			local problem = rules.lock(session, userId, payload.rev, now)
			if problem then
				return problem
			end
			local profile = deps.read(player)
			problem = if profile
				then rules.check(profile, session.offers[side], session.offers[3 - side], tradable)
				else "noSave"
			if problem then
				rules.reopen(session, now)
			end
			return problem
		elseif op == "confirm" then
			return rules.confirm(session, userId, payload.rev, now)
		end
		return "failed"
	end

	function service.join(player: any)
		local userId = player.UserId
		if online[userId] and online[userId] ~= player then
			service.leave(online[userId])
		end
		online[userId] = player
		limits[userId] = {
			actions = { from = 0, count = 0 },
			requests = { from = 0, count = 0 },
			nextRequest = 0,
			snoozed = {},
		}
		deliver(player)
		for otherId, other in table.clone(online) do
			if otherId ~= userId then
				reconcile(player, other)
			end
		end
		local profile = deps.read(player)
		if profile then
			for _, hold in rules.sanitize(profile[rules.FIELD]).open do
				say(player, if hold.state == "held" then "waiting" else "owed")
				break
			end
		end
	end

	-- Must run before the profile is released, so held items get back into the last save.
	function service.leave(player: any)
		local userId = player.UserId
		if online[userId] ~= player then
			return
		end
		for _, session in table.clone(sessions) do
			if rules.sideOf(session, userId) then
				endSession(session, "left", userId)
			end
		end
		online[userId] = nil
		limits[userId] = nil
		busy[userId] = nil
	end

	-- May yield, because it retries saves.
	function service.tick()
		local now = deps.now()
		for _, session in table.clone(sessions) do
			if rules.expired(session, now) then
				endSession(session, "expired")
			end
		end
		for _, player in table.clone(online) do
			deliver(player)
			local profile = deps.read(player)
			for _, hold in if profile then rules.sanitize(profile[rules.FIELD]).open else {} do
				if online[hold.with] and hold.state == "held" then
					reconcile(player, online[hold.with])
				end
			end
		end
		for id in table.clone(settling) do
			settle(id)
		end
	end

	-- For support, when the other player never comes back. A wrong guess copies or loses the items.
	function service.resolveHeld(player: any, id: string, wentThrough: boolean): boolean
		if sessions[id] or stateOf(player, id) ~= "held" then
			return false
		end
		change(player, function(draft: any)
			rules.decide(draft, id, wentThrough)
		end)
		return stateOf(player, id) ~= "held"
	end

	-- May yield on the last confirm, while both profiles are saved.
	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" or payload.kind ~= "trade" then
			return false
		end
		local userId, now, op = player.UserId, deps.now(), payload.op
		if online[userId] ~= player or not rules.allow(limits[userId].actions, now, ACTION_LIMIT, ACTION_WINDOW) then
			return true
		end
		if op == "request" then
			request(player, payload.target)
			return true
		elseif op == "requests" then
			if type(payload.on) == "boolean" and deps.read(player) then
				change(player, function(draft: any)
					local saved = rules.sanitize(draft[rules.FIELD])
					saved.off = not payload.on
					draft[rules.FIELD] = saved
				end)
			end
			return true
		end
		local session = if type(payload.id) == "string" then sessions[payload.id] else nil
		if not session or not rules.sideOf(session, userId) then
			return true
		end
		if rules.expired(session, now) then
			endSession(session, "expired")
			return true
		elseif op == "cancel" then
			-- Always allowed, even with an old revision: backing out can't hurt anyone.
			if session.phase == "request" and userId == session.players[2] then
				limits[userId].snoozed[session.players[1]] = now + DECLINE_SECONDS
				endSession(session, "declined", userId)
			else
				endSession(session, "cancelled", userId)
			end
			return true
		end
		local problem = act(player, session, payload)
		if problem then
			say(player, problem)
		end
		push(session)
		if not problem and session.phase == "saving" then
			execute(session)
		end
		return true
	end

	return service
end

return TradingService
