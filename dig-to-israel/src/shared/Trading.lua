--!strict
-- Player-to-player trading. Part 1 is the session state machine, part 2 moves items inside one profile.
local Trading = {}

export type Items = { [string]: number }
export type Session = {
	id: string,
	players: { number }, -- user ids: [1] asked, [2] was asked
	phase: string, -- request -> open -> saving -> closed
	rev: number,
	offers: { Items },
	locked: { boolean },
	confirmed: { boolean },
	lockAt: number,
	expiresAt: number,
	reason: string?,
}
export type Receipt = { id: string, at: number, with: number, gave: Items, got: Items }
-- held: outcome not known yet. back: called off, `gave` is owed. due: went through, `got` is owed.
export type Hold = Receipt & { state: string }
export type Done = Receipt & { settled: boolean }
export type Saved = { off: boolean, open: { Hold }, done: { Done } }

Trading.FIELD = "trades"

-- Only these kinds can be traded. Tools and coins never have a key like this.
Trading.KINDS = { pet = true, hat = true, gearPack = true } :: { [string]: boolean }
Trading.RARITIES = { "Common", "Uncommon", "Rare", "Legendary", "Mythical", "Divine", "Mystic" } :: { string }

Trading.MAX_STACK = 99
Trading.MAX_KEYS = 80
Trading.OFFER_KEYS = 8
Trading.REQUEST_SECONDS = 30
Trading.IDLE_SECONDS = 120
Trading.SAVE_SECONDS = 60
Trading.LOCK_COOLDOWN = 3
Trading.KEEP_DONE = 10 -- finished receipts kept for support
Trading.MAX_UNSETTLED = 5 -- unproven receipts are never dropped, so trading pauses at this many

Trading.TEXT = {
	backlog = "Your last trades are still saving. Try again soon!",
	blocked = "That player isn't taking trade requests.",
	busy = "That player is busy right now.",
	cancelled = "The trade was called off. Everyone keeps their items.",
	cooldown = "The offer just changed. Take a look, then lock it in.",
	declined = "They said no thanks to trading this time.",
	empty = "Add an item first!",
	equipped = "You're using that one! You need a spare to trade it.",
	expired = "The trade timed out. Everyone keeps their items.",
	failed = "The trade didn't work. Everyone keeps their items.",
	full = "There isn't enough room for those items.",
	gone = "One of those items isn't there any more.",
	inTrade = "Finish the trade you're in first!",
	left = "The other player left. You keep your items.",
	noSave = "Trading is off because this game isn't saving right now.",
	notLocked = "Both players need to lock in first.",
	partner = "That player can't trade right now.",
	save = "The trade couldn't be saved. Everyone keeps their items.",
	stale = "The offer changed! Check it again.",
	tooSoon = "Wait a moment before you ask again.",
	untradable = "That item can't be traded.",
	waiting = "One trade is still finishing. Your items are safe! Play in the same server as the other player to finish it.",
	owed = "Items from a trade are waiting for you. Make some room in your inventory!",
	delivered = "Items from an earlier trade are back in your inventory!",
} :: { [string]: string }

local function whole(value: any, low: number, high: number): boolean
	return type(value) == "number" and value >= low and value <= high and value == math.floor(value)
end

---------------------------------------------------------------- 1. the session

function Trading.new(id: string, from: number, to: number, now: number): Session
	return {
		id = id,
		players = { from, to },
		phase = "request",
		rev = 1,
		offers = { {}, {} },
		locked = { false, false },
		confirmed = { false, false },
		lockAt = now,
		expiresAt = now + Trading.REQUEST_SECONDS,
		reason = nil,
	}
end

function Trading.sideOf(session: Session, forPlayer: any): number?
	return table.find(session.players, forPlayer)
end

function Trading.expired(session: Session, now: number): boolean
	return session.phase ~= "closed" and now >= session.expiresAt
end

-- Every step below returns nil when it worked, otherwise a key of Trading.TEXT.
local function refuse(session: Session, forPlayer: any, rev: any, now: number, phase: string): string?
	if not Trading.sideOf(session, forPlayer) or session.phase ~= phase then
		return "failed"
	elseif Trading.expired(session, now) then
		return "expired"
	elseif rev ~= session.rev then
		return "stale"
	end
	return nil
end

-- Clears both sides' agreement. The new revision makes every click already on its way stale.
function Trading.reopen(session: Session, now: number)
	session.phase = "open"
	session.rev += 1
	session.locked = { false, false }
	session.confirmed = { false, false }
	session.lockAt = now + Trading.LOCK_COOLDOWN
	session.expiresAt = now + Trading.IDLE_SECONDS
end

function Trading.accept(session: Session, forPlayer: any, rev: any, now: number): string?
	local problem = refuse(session, forPlayer, rev, now, "request")
	if problem then
		return problem
	elseif Trading.sideOf(session, forPlayer) ~= 2 then
		return "failed"
	end
	Trading.reopen(session, now)
	return nil
end

-- `offer` replaces that side's whole offer and must come from cleanOffer.
function Trading.offer(session: Session, forPlayer: any, rev: any, offer: Items, now: number): string?
	local problem = refuse(session, forPlayer, rev, now, "open")
	if problem then
		return problem
	end
	session.offers[Trading.sideOf(session, forPlayer) :: number] = table.clone(offer)
	Trading.reopen(session, now)
	return nil
end

function Trading.lock(session: Session, forPlayer: any, rev: any, now: number): string?
	local problem = refuse(session, forPlayer, rev, now, "open")
	if problem then
		return problem
	elseif now < session.lockAt then
		return "cooldown"
	elseif next(session.offers[1]) == nil and next(session.offers[2]) == nil then
		return "empty"
	end
	session.locked[Trading.sideOf(session, forPlayer) :: number] = true
	session.expiresAt = now + Trading.IDLE_SECONDS
	return nil
end

-- The second confirm moves the session to "saving": time to execute.
function Trading.confirm(session: Session, forPlayer: any, rev: any, now: number): string?
	local problem = refuse(session, forPlayer, rev, now, "open")
	if problem then
		return problem
	elseif not (session.locked[1] and session.locked[2]) then
		return "notLocked"
	end
	session.confirmed[Trading.sideOf(session, forPlayer) :: number] = true
	session.expiresAt = now + Trading.IDLE_SECONDS
	if session.confirmed[1] and session.confirmed[2] then
		session.phase = "saving"
		session.expiresAt = now + Trading.SAVE_SECONDS
	end
	return nil
end

-- False when it was already closed, so an ending is only handled once.
function Trading.close(session: Session, reason: string): boolean
	if session.phase == "closed" then
		return false
	end
	session.phase = "closed"
	session.reason = reason
	return true
end

-- One player's side of the table. Nil for anyone who isn't in the trade.
function Trading.view(session: Session, forPlayer: any): any
	local you = Trading.sideOf(session, forPlayer)
	if not you then
		return nil
	end
	local them = 3 - you
	return {
		id = session.id,
		phase = session.phase,
		reason = session.reason,
		rev = session.rev,
		partner = session.players[them],
		incoming = you == 2,
		yourOffer = table.clone(session.offers[you]),
		theirOffer = table.clone(session.offers[them]),
		youLocked = session.locked[you],
		theyLocked = session.locked[them],
		youConfirmed = session.confirmed[you],
		theyConfirmed = session.confirmed[them],
		youGetNothing = next(session.offers[them]) == nil,
		lockAt = session.lockAt,
		expiresAt = session.expiresAt,
	}
end

-- Counts one use in a fixed window. False when the window is used up.
function Trading.allow(bucket: { from: number, count: number }, now: number, limit: number, window: number): boolean
	if now - bucket.from >= window or now < bucket.from then
		bucket.from, bucket.count = now, 0
	end
	if bucket.count >= limit then
		return false
	end
	bucket.count += 1
	return true
end

---------------------------------------------------------------- 2. one profile

function Trading.isTradableKey(key: any): boolean
	if type(key) ~= "string" or #key > 60 then
		return false
	end
	local kind, _, rarity = string.match(key, "^(%a+):(%w[%w ]*):(%a+)$")
	return kind ~= nil and Trading.KINDS[kind :: string] == true and table.find(Trading.RARITIES, rarity :: string) ~= nil
end

-- Copies a client's offer, or returns nil when any part of it is wrong.
function Trading.cleanOffer(raw: any): Items?
	if type(raw) ~= "table" then
		return nil
	end
	local offer: Items, keys = {}, 0
	for key, count in raw do
		keys += 1
		if keys > Trading.OFFER_KEYS or not Trading.isTradableKey(key) or not whole(count, 1, Trading.MAX_STACK) then
			return nil
		end
		offer[key] = count
	end
	return offer
end

local function itemsOf(profile: any): any
	return if type(profile.items) == "table" then profile.items else {}
end

local function stack(items: any, key: string): number
	local count = items[key]
	return if whole(count, 0, 1e9) then count else 0
end

-- The inventory after `minus` leaves and `plus` arrives, or nil and why not.
local function moved(items: any, minus: Items, plus: Items): (any, string?)
	local out = table.clone(items)
	for key, count in minus do
		local left = stack(out, key) - count
		if left < 0 then
			return nil, "gone"
		end
		out[key] = if left > 0 then left else nil
	end
	for key, count in plus do
		local total = stack(out, key) + count
		if total > Trading.MAX_STACK then
			return nil, "full"
		end
		out[key] = total
	end
	local keys = 0
	for _ in out do
		keys += 1
	end
	if keys > Trading.MAX_KEYS and next(plus) ~= nil then
		return nil, "full"
	end
	return out, nil
end

-- Can this profile give `give` and end up holding `get`? Nil when it can.
function Trading.check(profile: any, give: Items, get: Items, tradable: ((key: string, profile: any) -> boolean)?): string?
	local items = itemsOf(profile)
	for key, count in give do
		if not Trading.isTradableKey(key) or (tradable and not tradable(key, profile)) then
			return "untradable"
		end
		local have = stack(items, key)
		local worn = profile.pet == key or profile.hat == key or profile.gearPack == key
		if have < count then
			return "gone"
		elseif worn and have - count < 1 then
			return "equipped"
		end
	end
	local _, problem = moved(items, give, get)
	return problem
end

local function cleanItems(raw: any): Items?
	if type(raw) ~= "table" then
		return nil
	end
	local out: Items = {}
	for key, count in raw do
		-- Looser than isTradableKey, so a later change to KINDS can't drop held items.
		if type(key) == "string" and #key <= 60 and whole(count, 1, Trading.MAX_STACK) then
			out[key] = count
		end
	end
	return out
end

local function cleanReceipt(raw: any, seen: { [string]: boolean }): any
	if type(raw) ~= "table" or type(raw.id) ~= "string" or #raw.id > 100 or seen[raw.id] then
		return nil
	end
	local gave, got = cleanItems(raw.gave), cleanItems(raw.got)
	if not gave or not got or not whole(raw.with, -1e15, 1e15) then
		return nil
	end
	seen[raw.id] = true
	return { id = raw.id, at = if whole(raw.at, 0, 1e12) then raw.at else 0, with = raw.with, gave = gave, got = got }
end

function Trading.default(): Saved
	return { off = false, open = {}, done = {} }
end

function Trading.sanitize(raw: any, _profile: any?, _now: number?): Saved
	local source: any = if type(raw) == "table" then raw else {}
	local saved = Trading.default()
	saved.off = source.off == true
	local seen: { [string]: boolean } = {}
	for _, entry in if type(source.done) == "table" then source.done else {} do
		local receipt = cleanReceipt(entry, seen)
		if receipt then
			receipt.settled = entry.settled == true
			table.insert(saved.done, receipt)
		end
	end
	for _, entry in if type(source.open) == "table" then source.open else {} do
		local receipt = cleanReceipt(entry, seen)
		if receipt then
			receipt.state = if entry.state == "back" or entry.state == "due" then entry.state else "held"
			table.insert(saved.open, receipt)
		end
	end
	return saved
end

local function indexOf(list: { any }, id: string): number?
	for index, entry in list do
		if entry.id == id then
			return index
		end
	end
	return nil
end

-- "held", "back", "due", "done", or nil when this profile knows nothing about the trade.
function Trading.stateOf(profile: any, id: string): string?
	local saved = Trading.sanitize(profile.trades)
	if indexOf(saved.done, id) then
		return "done"
	end
	local index = indexOf(saved.open, id)
	return if index then saved.open[index].state else nil
end

-- True while too many trades still wait for proof that both halves were saved.
function Trading.backlogged(profile: any): boolean
	local saved = Trading.sanitize(profile.trades)
	local count = #saved.open
	for _, receipt in saved.done do
		if not receipt.settled then
			count += 1
		end
	end
	return count >= Trading.MAX_UNSETTLED
end

function Trading.receipt(session: Session, side: number, now: number): Receipt
	return {
		id = session.id,
		at = now,
		with = session.players[3 - side],
		gave = table.clone(session.offers[side]),
		got = table.clone(session.offers[3 - side]),
	}
end

-- Step 1: takes `gave` out of the inventory and parks it in the receipt.
function Trading.hold(draft: any, receipt: Receipt, tradable: ((key: string, profile: any) -> boolean)?): boolean
	local saved = Trading.sanitize(draft.trades)
	if indexOf(saved.open, receipt.id) or indexOf(saved.done, receipt.id) then
		return false
	elseif Trading.check(draft, receipt.gave, receipt.got, tradable) then
		return false
	end
	draft.items = moved(itemsOf(draft), receipt.gave, {})
	local entry: any = table.clone(receipt)
	entry.state = "held"
	table.insert(saved.open, entry)
	draft.trades = saved
	return true
end

-- Is there room right now for what a held trade will bring?
function Trading.hasRoom(profile: any, id: string): boolean
	local saved = Trading.sanitize(profile.trades)
	local index = indexOf(saved.open, id)
	return index ~= nil and moved(itemsOf(profile), {}, saved.open[index].got) ~= nil
end

local function finish(saved: Saved, index: number)
	local entry = table.remove(saved.open, index) :: any
	entry.state = nil
	entry.settled = false
	table.insert(saved.done, entry)
end

-- Step 2: pays out `got` and keeps the receipt.
function Trading.commit(draft: any, id: string): boolean
	local saved = Trading.sanitize(draft.trades)
	local index = indexOf(saved.open, id)
	if not index or saved.open[index].state ~= "held" then
		return false
	end
	local items = moved(itemsOf(draft), {}, saved.open[index].got)
	if not items then
		return false
	end
	draft.items = items
	finish(saved, index)
	draft.trades = saved
	return true
end

-- Undoes commit. Only valid straight after it, before anything else can touch the items.
function Trading.revert(draft: any, id: string): boolean
	local saved = Trading.sanitize(draft.trades)
	local index = indexOf(saved.done, id)
	if not index then
		return false
	end
	local items = moved(itemsOf(draft), saved.done[index].got, {})
	if not items then
		return false
	end
	draft.items = items
	local entry = table.remove(saved.done, index) :: any
	entry.settled = nil
	entry.state = "held"
	table.insert(saved.open, entry)
	draft.trades = saved
	return true
end

-- Hands over whatever is owed and fits. Returns how many trades were cleared up.
function Trading.deliver(draft: any): number
	local saved = Trading.sanitize(draft.trades)
	local cleared = 0
	for index = #saved.open, 1, -1 do
		local entry = saved.open[index]
		if entry.state ~= "held" then
			local items = moved(itemsOf(draft), {}, if entry.state == "due" then entry.got else entry.gave)
			if items then
				draft.items = items
				if entry.state == "due" then
					finish(saved, index)
				else
					table.remove(saved.open, index)
				end
				cleared += 1
			end
		end
	end
	draft.trades = saved
	return cleared
end

-- Decides a held trade: it went through, or it was called off. Then delivers what fits.
function Trading.decide(draft: any, id: string, wentThrough: boolean): boolean
	local saved = Trading.sanitize(draft.trades)
	local index = indexOf(saved.open, id)
	if not index or saved.open[index].state ~= "held" then
		return false
	end
	saved.open[index].state = if wentThrough then "due" else "back"
	draft.trades = saved
	Trading.deliver(draft)
	return true
end

-- The partner's half is known to be in the cloud, so this receipt may be dropped one day.
function Trading.settle(draft: any, id: string)
	local saved = Trading.sanitize(draft.trades)
	local index = indexOf(saved.done, id)
	if index then
		saved.done[index].settled = true
	end
	local settled = 0
	for at = #saved.done, 1, -1 do
		if saved.done[at].settled then
			settled += 1
			if settled > Trading.KEEP_DONE then
				table.remove(saved.done, at)
			end
		end
	end
	draft.trades = saved
end

-- For the State snapshot: the request setting, and trades still waiting for something.
function Trading.status(profile: any): any
	local saved = Trading.sanitize(profile.trades)
	return { requestsOff = saved.off, waiting = saved.open }
end

return Trading
