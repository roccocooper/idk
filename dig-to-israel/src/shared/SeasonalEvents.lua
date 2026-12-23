--!strict
-- Seasonal events: Hebrew calendar dates, reward tracks and their saved progress. Pure.
local SeasonalEvents = {}

export type Event = {
	id: string,
	name: string,
	points: string,
	title: string,
	greeting: string,
	-- How many calendar days the event runs, counting the first day.
	days: number,
	-- A Hebrew date, or a fixed Gregorian one.
	hebrew: { month: string, day: number, shift: boolean? }?,
	fixed: { month: number, day: number }?,
}

-- `year` is the Hebrew year for Hebrew dates and the Gregorian year for fixed ones.
export type Window = { event: Event, year: number, key: string, starts: number, ends: number }

type Run = { days: { number }, paid: number, title: boolean }

SeasonalEvents.FIELD = "season"

local DAY = 86400
-- Hebrew dates open at 18:00 UTC the evening before: after nightfall in Jerusalem on every date used here.
SeasonalEvents.OPEN_HOUR = 18
-- Every event closes at 08:00 UTC after its last day: past sundown everywhere in the Americas and Hawaii.
SeasonalEvents.CLOSE_HOUR = 8

SeasonalEvents.DAILY_CAP = 500
SeasonalEvents.SWING_POINTS = 1
SeasonalEvents.FULL_BAG_POINTS = 10
local MAX_SWINGS = 10
local MAX_COINS = 1e12
local MAX_DAYS = 40
local MAX_DAY_POINTS = 1e6

-- The full track is four capped days. Coins are for rebirth 0.
SeasonalEvents.STEPS = {
	{ points = 100, coins = 150 },
	{ points = 250, coins = 250 },
	{ points = 450, coins = 400 },
	{ points = 700, coins = 600 },
	{ points = 1000, coins = 800 },
	{ points = 1300, coins = 1000 },
	{ points = 1650, coins = 1300 },
	{ points = 2000, coins = 2000 },
}

-- Never put an event on a solemn day. If two events overlap, the first row wins.
SeasonalEvents.EVENTS = {
	{
		id = "Hanukkah", name = "Hanukkah", points = "Lights", title = "Lamplighter", days = 8,
		greeting = "Happy Hanukkah! Dig and sell to gather Lights.",
		hebrew = { month = "Kislev", day = 25 },
	},
	{
		id = "TuBiShvat", name = "Tu BiShvat", points = "Seeds", title = "TreePlanter", days = 7,
		greeting = "Happy birthday, trees! Dig and sell to gather Seeds.",
		hebrew = { month = "Shvat", day = 15 },
	},
	{
		id = "Purim", name = "Purim", points = "Treats", title = "Merrymaker", days = 7,
		greeting = "Happy Purim! Dig and sell to gather Treats to share.",
		hebrew = { month = "Adar", day = 14 },
	},
	{
		id = "Pesach", name = "Pesach", points = "Footsteps", title = "WayfarerOfSpring", days = 8,
		greeting = "Happy Pesach! Dig and sell to gather Footsteps.",
		hebrew = { month = "Nisan", day = 15 },
	},
	{
		id = "YomHaAtzmaut", name = "Yom HaAtzmaut", points = "Ribbons", title = "BlueAndWhite", days = 7,
		greeting = "Happy Yom HaAtzmaut! Dig and sell to gather Ribbons.",
		hebrew = { month = "Iyar", day = 5, shift = true },
	},
	{
		id = "SummerDig", name = "Summer Dig Festival", points = "Sunbeams", title = "SummerDigger", days = 14,
		greeting = "The Summer Dig Festival is on! Dig and sell to gather Sunbeams.",
		fixed = { month = 8, day = 17 },
	},
	{
		id = "Sukkot", name = "Sukkot", points = "Branches", title = "SukkahBuilder", days = 7,
		greeting = "Happy Sukkot! Dig and sell to gather Branches for the sukkah.",
		hebrew = { month = "Tishrei", day = 15 },
	},
} :: { Event }

local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

local function whole(value: any): boolean
	return finite(value) and value % 1 == 0
end

-- Calendar. Dates are whole days since 1970-01-01 -----------------------------

function SeasonalEvents.gregorianToDays(year: number, month: number, day: number): number
	local y = if month <= 2 then year - 1 else year
	local era = y // 400
	local yearOfEra = y - era * 400
	local dayOfYear = (153 * ((month + 9) % 12) + 2) // 5 + day - 1
	return era * 146097 + yearOfEra * 365 + yearOfEra // 4 - yearOfEra // 100 + dayOfYear - 719468
end

function SeasonalEvents.daysToGregorian(days: number): (number, number, number)
	local z = days + 719468
	local era = z // 146097
	local doe = z - era * 146097
	local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
	local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
	local mp = (5 * doy + 2) // 153
	local month = if mp < 10 then mp + 3 else mp - 9
	return yoe + era * 400 + (if month <= 2 then 1 else 0), month, doy - (153 * mp + 2) // 5 + 1
end

-- 0 is Sunday.
function SeasonalEvents.weekday(days: number): number
	return (days + 4) % 7
end

function SeasonalEvents.isLeap(year: number): boolean
	return (7 * year + 1) % 19 < 7
end

-- Days from the calendar's epoch to the molad of Tishrei. The 12084 parts already include the
-- noon rule (molad zaken); the last test is the rule that keeps the new year off Sunday, Wednesday and Friday.
local function elapsedDays(year: number): number
	local months = (235 * year - 234) // 19
	local parts = 12084 + 13753 * months
	local day = 29 * months + parts // 25920
	return if 3 * (day + 1) % 7 < 3 then day + 1 else day
end

-- The first of Tishrei.
function SeasonalEvents.hebrewNewYear(year: number): number
	local before, this, after = elapsedDays(year - 1), elapsedDays(year), elapsedDays(year + 1)
	-- The two rarer postponements: no year may last 356 days, and none may last 382.
	local delay = if after - this == 356 then 2 elseif this - before == 382 then 1 else 0
	return this + delay - 2092590
end

local function monthStart(year: number, month: string): number
	local newYear, nextYear = SeasonalEvents.hebrewNewYear(year), SeasonalEvents.hebrewNewYear(year + 1)
	-- Nisan to Elul is always 177 days, so spring months count back from the next new year.
	local nisan = nextYear - 177
	if month == "Tishrei" then
		return newYear
	elseif month == "Kislev" then
		return newYear + 30 + (if (nextYear - newYear) % 10 == 5 then 30 else 29)
	elseif month == "Shvat" then
		return nisan - 29 - 30 - (if SeasonalEvents.isLeap(year) then 30 else 0)
	elseif month == "Adar" then
		-- The Adar next to Nisan, which is Adar II in a leap year.
		return nisan - 29
	elseif month == "Nisan" then
		return nisan
	elseif month == "Iyar" then
		return nisan + 30
	end
	error(`unknown Hebrew month {month}`)
end

function SeasonalEvents.hebrewToDays(year: number, month: string, day: number): number
	return monthStart(year, month) + day - 1
end

-- Yom HaAtzmaut moves so that it and Yom HaZikaron before it stay clear of Shabbat (rule since 2004).
local function independenceShift(days: number): number
	local weekday = SeasonalEvents.weekday(days)
	if weekday == 5 then
		return days - 1
	elseif weekday == 6 then
		return days - 2
	elseif weekday == 1 then
		return days + 1
	end
	return days
end

-- The first daytime date of an event, as days since 1970.
function SeasonalEvents.firstDay(event: Event, year: number): number
	local hebrew, fixed = event.hebrew, event.fixed
	if hebrew then
		local days = SeasonalEvents.hebrewToDays(year, hebrew.month, hebrew.day)
		return if hebrew.shift then independenceShift(days) else days
	elseif fixed then
		return SeasonalEvents.gregorianToDays(year, fixed.month, fixed.day)
	end
	error(`event {event.id} has no date`)
end

function SeasonalEvents.window(event: Event, year: number): Window
	local first = SeasonalEvents.firstDay(event, year)
	return {
		event = event,
		year = year,
		key = `{event.id}:{year}`,
		starts = first * DAY - (if event.hebrew then (24 - SeasonalEvents.OPEN_HOUR) * 3600 else 0),
		ends = (first + event.days) * DAY + SeasonalEvents.CLOSE_HOUR * 3600,
	}
end

local function validTime(now: any): boolean
	return finite(now) and now >= 0 and now < 2e11
end

-- Calls `visit` with this event's windows from last Gregorian year to `ahead` years on.
local function eachWindow(now: number, ahead: number, visit: (Window) -> ())
	local year = SeasonalEvents.daysToGregorian(now // DAY)
	for _, event in SeasonalEvents.EVENTS do
		local base = if event.hebrew then year + 3760 else year
		for offset = -1, ahead do
			visit(SeasonalEvents.window(event, base + offset))
		end
	end
end

-- The last answer of `active`, good for one UTC hour: windows open and close on the hour.
-- Digging asks many times a second, and the calendar maths is too slow for that.
local cachedHour = -1
local cachedWindow: Window? = nil

-- The event running at `now`, or nil.
function SeasonalEvents.active(now: number): Window?
	if not validTime(now) then
		return nil
	end
	local hour = now // 3600
	if hour == cachedHour then
		return cachedWindow
	end
	local found: Window? = nil
	eachWindow(now, 1, function(window)
		if not found and now >= window.starts and now < window.ends then
			found = window
		end
	end)
	cachedHour, cachedWindow = hour, found
	return found
end

-- The next event to start after `now`, also while another one is running.
function SeasonalEvents.next(now: number): Window?
	if not validTime(now) then
		return nil
	end
	local found: Window? = nil
	eachWindow(now, 2, function(window)
		if window.starts > now and (not found or window.starts < (found :: Window).starts) then
			found = window
		end
	end)
	return found
end

-- Saved progress --------------------------------------------------------------

function SeasonalEvents.default(): any
	return { runs = {} }
end

local function total(run: Run): number
	local sum = 0
	for _, points in run.days do
		sum += points
	end
	return sum
end

local function stepBit(step: number): number
	return bit32.lshift(1, step - 1)
end

local function reachedMask(points: number): number
	local mask = 0
	for index, step in SeasonalEvents.STEPS do
		if points >= step.points then
			mask += stepBit(index)
		end
	end
	return mask
end

local function eventOfKey(key: any): (Event?, number)
	if type(key) ~= "string" then
		return nil, 0
	end
	local id, digits = string.match(key, "^(%w+):([1-9]%d%d%d)$")
	for _, event in SeasonalEvents.EVENTS do
		if event.id == id then
			return event, tonumber(digits) :: number
		end
	end
	return nil, 0
end

local function sanitizeRun(raw: any): Run?
	if type(raw) ~= "table" then
		return nil
	end
	local days: { number } = {}
	if type(raw.days) == "table" then
		local last = 0
		for index = 1, MAX_DAYS do
			local points = raw.days[index]
			days[index] = if finite(points) and points > 0 then math.min(points // 1, MAX_DAY_POINTS) else 0
			if days[index] > 0 then
				last = index
			end
		end
		for index = MAX_DAYS, last + 1, -1 do
			days[index] = nil
		end
	end
	local run: Run = { days = days, paid = 0, title = raw.title == true }
	-- An unreadable paid mark counts as paid, so damage can never pay a step twice.
	run.paid = if whole(raw.paid) and raw.paid >= 0 and raw.paid < 2 ^ 32
		then bit32.band(raw.paid, 2 ^ #SeasonalEvents.STEPS - 1)
		else reachedMask(total(run))
	if #days == 0 and run.paid == 0 then
		return nil
	end
	return run
end

function SeasonalEvents.sanitize(raw: any, _profile: any?, _now: number?): any
	local clean = SeasonalEvents.default()
	if type(raw) == "table" and type(raw.runs) == "table" then
		for key, value in raw.runs do
			if eventOfKey(key) then
				clean.runs[key] = sanitizeRun(value)
			end
		end
	end
	return clean
end

local function runsOf(profile: any): { [string]: Run }
	return SeasonalEvents.sanitize(if type(profile) == "table" then profile.season else nil).runs
end

local function openField(draft: any): { [string]: Run }
	draft.season = SeasonalEvents.sanitize(draft.season)
	return draft.season.runs
end

-- Rewards ---------------------------------------------------------------------

function SeasonalEvents.stepCoins(step: number, rebirths: any): number
	local count = if finite(rebirths) then math.max(0, rebirths) else 0
	local coins = SeasonalEvents.STEPS[step].coins * (count + 1) ^ 1.65
	return math.min(MAX_COINS, math.round(coins / 10) * 10)
end

-- Marks every step in `mask` as paid, then adds its coins.
local function pay(draft: any, run: Run, mask: number): (number, number)
	local coins, count = 0, 0
	for index in SeasonalEvents.STEPS do
		if bit32.btest(mask, stepBit(index)) then
			coins += SeasonalEvents.stepCoins(index, draft.rebirths)
			count += 1
		end
	end
	run.paid = bit32.bor(run.paid, mask)
	local held = if finite(draft.coins) then draft.coins else 0
	draft.coins = math.clamp(held + coins, 0, MAX_COINS)
	return coins, count
end

local function positive(value: any): boolean
	return finite(value) and value > 0
end

function SeasonalEvents.pointsFor(facts: any): number
	if type(facts) ~= "table" then
		return 0
	end
	local points = 0
	if positive(facts.swings) then
		points += math.min(facts.swings // 1, MAX_SWINGS) * SeasonalEvents.SWING_POINTS
	end
	if positive(facts.sellItems) or positive(facts.sellCoins) then
		local fill = if finite(facts.sellFill) then math.clamp(facts.sellFill, 0, 1) else 0
		points += math.max(1, math.round(fill * SeasonalEvents.FULL_BAG_POINTS))
	end
	return points
end

-- Adds points. Returns a table when a step was reached or today's points are complete.
function SeasonalEvents.record(draft: any, facts: any, now: number, _random: any?): any?
	local gained = SeasonalEvents.pointsFor(facts)
	local window = if gained > 0 then SeasonalEvents.active(now) else nil
	if not window then
		return nil
	end
	local runs = openField(draft)
	local run: Run = runs[window.key] or { days = {}, paid = 0, title = false }
	local today = (now - window.starts) // DAY + 1
	local had = run.days[today] or 0
	local has = math.min(had + gained, math.max(had, SeasonalEvents.DAILY_CAP))
	if has == had then
		return nil
	end
	local before = total(run)
	-- One count per event day, with no gaps, so a clock that jumps cannot reset a cap.
	for index = #run.days + 1, today do
		run.days[index] = 0
	end
	run.days[today] = has
	runs[window.key] = run

	local reached: number? = nil
	for index, step in SeasonalEvents.STEPS do
		if before < step.points and before + has - had >= step.points then
			reached = index
		end
	end
	local capped = has >= SeasonalEvents.DAILY_CAP
	if not reached and not capped then
		return nil
	end
	return { event = window.event.id, name = window.event.name, points = window.event.points, reached = reached, capped = capped }
end

-- True when claiming `step` of the running event would pay.
function SeasonalEvents.canClaim(profile: any, step: any, now: number): boolean
	local window = SeasonalEvents.active(now)
	if not window or not whole(step) or not SeasonalEvents.STEPS[step] then
		return false
	end
	local run = runsOf(profile)[window.key]
	return run ~= nil and total(run) >= SeasonalEvents.STEPS[step].points and not bit32.btest(run.paid, stepBit(step))
end

function SeasonalEvents.claim(draft: any, step: any, now: number): any?
	if not SeasonalEvents.canClaim(draft, step, now) then
		return nil
	end
	local window = SeasonalEvents.active(now) :: Window
	local coins = pay(draft, openField(draft)[window.key], stepBit(step))
	return { event = window.event.id, name = window.event.name, step = step, coins = coins }
end

local function owed(key: string, run: Run, now: number): number
	local event, year = eventOfKey(key)
	local window = SeasonalEvents.window(event :: Event, year)
	-- Before the start means the clock moved back or the save is from the future: pay then too.
	if now >= window.starts and now < window.ends then
		return 0
	end
	return bit32.band(reachedMask(total(run)), bit32.bnot(run.paid))
end

-- True when an event that is not running still owes reached steps.
function SeasonalEvents.isOwed(profile: any, now: number): boolean
	if validTime(now) then
		for key, run in runsOf(profile) do
			if owed(key, run, now) ~= 0 then
				return true
			end
		end
	end
	return false
end

-- Pays every reached, unclaimed step of events that are not running.
function SeasonalEvents.settle(draft: any, now: number): { any }
	local results: { any } = {}
	if not SeasonalEvents.isOwed(draft, now) then
		return results
	end
	for key, run in openField(draft) do
		local mask = owed(key, run, now)
		if mask ~= 0 then
			local coins, steps = pay(draft, run, mask)
			local event = eventOfKey(key) :: Event
			table.insert(results, { event = event.id, name = event.name, steps = steps, coins = coins })
		end
	end
	return results
end

local LAST_BIT = stepBit(#SeasonalEvents.STEPS)

function SeasonalEvents.isTitleOwed(profile: any): boolean
	for _, run in runsOf(profile) do
		if bit32.btest(run.paid, LAST_BIT) and not run.title then
			return true
		end
	end
	return false
end

-- Hands over the title of every finished track once. A grant that errors is tried again on a later join.
function SeasonalEvents.grantTitles(draft: any, grant: (any, string) -> ())
	if not SeasonalEvents.isTitleOwed(draft) then
		return
	end
	for key, run in openField(draft) do
		if bit32.btest(run.paid, LAST_BIT) and not run.title then
			run.title = pcall(grant, draft, (eventOfKey(key) :: Event).title)
		end
	end
end

-- Client view -----------------------------------------------------------------

function SeasonalEvents.view(profile: any, now: number): any
	local shown: any = {}
	local window = SeasonalEvents.active(now)
	if window then
		local run: Run = runsOf(profile)[window.key] or { days = {}, paid = 0, title = false }
		local points = total(run)
		local steps, ready = {}, 0
		for index, step in SeasonalEvents.STEPS do
			local state = "locked"
			if bit32.btest(run.paid, stepBit(index)) then
				state = "claimed"
			elseif points >= step.points then
				state = "ready"
				ready += 1
			end
			steps[index] = {
				points = step.points,
				coins = SeasonalEvents.stepCoins(index, if type(profile) == "table" then profile.rebirths else 0),
				state = state,
			}
		end
		shown.active = {
			id = window.event.id,
			name = window.event.name,
			pointsName = window.event.points,
			title = window.event.title,
			points = points,
			today = run.days[(now - window.starts) // DAY + 1] or 0,
			dailyCap = SeasonalEvents.DAILY_CAP,
			endsAt = window.ends,
			ready = ready,
			steps = steps,
		}
	end
	local coming = SeasonalEvents.next(now)
	if coming then
		shown.next = { id = coming.event.id, name = coming.event.name, startsAt = coming.starts }
	end
	return shown
end

return SeasonalEvents
