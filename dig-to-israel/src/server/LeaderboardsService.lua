--!strict
-- Sends scores to the injected `deps.board` adapter and caches the top rows.
-- Every adapter call may yield, so all of them run in their own coroutine.
local LeaderboardsService = {}

local FINAL_TRIES = 5

type Entry = { key: string, value: number }
type Session = {
	player: any,
	userId: number,
	sent: { [string]: number },
	nextAt: number,
	busy: boolean,
	-- Set by leave: the last scores, read before the profile is released.
	final: { Entry }?,
	tries: number,
}
type Cached = { rows: { any }, at: number }

function LeaderboardsService.new(deps: any): any
	local rules = deps.rules
	local live = deps.live == true
	local board = deps.board
	local service: any = {}

	local sessions: { [any]: Session } = {}
	-- Players who left and whose last scores are not all accepted yet.
	local leaving: { [Session]: boolean } = {}
	local cache: { [string]: Cached } = {}
	local failing: { [string]: boolean } = {}
	local refreshAt: { [string]: number } = {}
	local refreshing = false

	local excluded: { [number]: boolean } = {}
	local excludedCount = 0
	for _, userId in deps.excluded or {} do
		if rules.isUserId(userId) and not excluded[userId] then
			excluded[userId] = true
			excludedCount += 1
		end
	end

	local function start(job: () -> ())
		local ok, problem = coroutine.resume(coroutine.create(job))
		if not ok then
			error(problem, 0)
		end
	end

	-- Fails closed: without a clear yes from the game nothing is submitted.
	local function allowed(session: Session): boolean
		if excluded[session.userId] or not deps.canSubmit then
			return false
		end
		local ok, answer = pcall(deps.canSubmit, session.player)
		return ok and answer == true
	end

	local function scores(session: Session): { Entry }
		if not allowed(session) then
			return {}
		end
		local ok, profile = pcall(deps.read, session.player)
		return if ok then rules.entries(profile, deps.now(), live) else {}
	end

	-- One pass over the boards. True when everything it tried was accepted.
	local function pass(session: Session, entries: { Entry }): boolean
		local final = session.final
		local clean = true
		for _, entry in entries do
			if entry.value > (session.sent[entry.key] or 0) then
				if not final and not allowed(session) then
					break
				end
				local ok, accepted = pcall(board.submit, entry.key, session.userId, entry.value)
				if ok and accepted == true then
					-- The value that was sent, not the current one: it may have risen meanwhile.
					session.sent[entry.key] = entry.value
				else
					clean = false
				end
				if session.final ~= final then
					break
				end
			end
		end
		return clean
	end

	local function flush(session: Session)
		if session.busy then
			return
		end
		session.busy = true
		session.nextAt = deps.now() + rules.SUBMIT_INTERVAL
		local final, clean
		repeat
			final = session.final
			clean = pass(session, final or scores(session))
		until session.final == final
		session.busy = false
		if final then
			session.tries += 1
			if clean or session.tries >= FINAL_TRIES then
				leaving[session] = nil
			end
		end
	end

	local function refresh()
		if refreshing then
			return
		end
		refreshing = true
		local current: { [string]: boolean } = {}
		for _, info in rules.BOARDS do
			local began = deps.now()
			local key = rules.boardKey(info, rules.week(began), live)
			current[key] = true
			if began >= (refreshAt[key] or 0) then
				local ok, raw = pcall(board.top, key, math.min(rules.SHOWN + excludedCount, rules.MAX_PAGE))
				local rows = if ok then rules.rows(raw, excluded) else nil
				if rows then
					cache[key] = { rows = rows, at = began }
				end
				failing[key] = rows == nil
				refreshAt[key] = began + (if rows then rules.REFRESH_INTERVAL else rules.REFRESH_RETRY)
			end
		end
		for key in refreshAt do
			if not current[key] then
				cache[key], failing[key], refreshAt[key] = nil, nil, nil
			end
		end
		refreshing = false
	end

	function service.join(player: any)
		if not board or sessions[player] or not rules.isUserId(player.UserId) then
			return
		end
		sessions[player] = {
			player = player,
			userId = player.UserId,
			sent = {},
			nextAt = deps.now() + rules.SUBMIT_INTERVAL,
			busy = false,
			tries = 0,
		}
	end

	-- Reads the profile before returning, so it can be released straight after.
	function service.leave(player: any)
		local session = sessions[player]
		if not session then
			return
		end
		sessions[player] = nil
		session.final = scores(session)
		leaving[session] = true
		start(function()
			flush(session)
		end)
	end

	function service.tick()
		if not board then
			return
		end
		local now = deps.now()
		local due: { Session } = {}
		local function consider(session: Session)
			if now >= session.nextAt and not session.busy then
				table.insert(due, session)
			end
		end
		for _, session in sessions do
			consider(session)
		end
		for session in leaving do
			consider(session)
		end
		for _, session in due do
			start(function()
				flush(session)
			end)
		end
		start(refresh)
	end

	-- Players whose final scores are being sent right now. For BindToClose: it leaves out
	-- failed ones, because a closing server has no time for their next try.
	function service.pending(): number
		local count = 0
		for session in leaving do
			if session.busy then
				count += 1
			end
		end
		return count
	end

	-- One board as the lobby should show it, or nil for an unknown id.
	function service.board(id: any): any
		local info = rules.findBoard(id)
		if not info then
			return nil
		end
		local now = deps.now()
		local week = rules.week(now)
		local key = rules.boardKey(info, week, live)
		local cached = cache[key]
		local age = if cached then math.max(0, now - cached.at) else nil
		local rows = {}
		for index, row in if cached then cached.rows else {} do
			rows[index] = table.clone(row)
		end
		return {
			id = info.id,
			title = info.title,
			unit = info.unit,
			rows = rows,
			age = age,
			ageText = rules.ageText(age),
			stale = failing[key] == true,
			endsAt = if info.weekly then rules.weekStart(week + 1) else nil,
		}
	end

	function service.boards(): { any }
		local all = {}
		for _, info in rules.BOARDS do
			local shown: any = service.board(info.id)
			table.insert(all, shown)
		end
		return all
	end

	-- Part of the shared service shape; this system has no messages and no actions.
	function service.announce(_player: any, _result: any) end

	function service.handle(_player: any, _payload: any): boolean
		return false
	end

	return service
end

return LeaderboardsService
