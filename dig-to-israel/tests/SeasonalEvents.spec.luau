--!strict
local TestKit = require("./support/testkit")
local Events = require("../src/shared/SeasonalEvents")
local SeasonalEventsService = require("../src/server/SeasonalEventsService")

local test, equal, truthy, falsy = TestKit.test, TestKit.equal, TestKit.truthy, TestKit.falsy

local DAY = 86400

local function at(year: number, month: number, day: number, hour: number?): number
	return Events.gregorianToDays(year, month, day) * DAY + (hour or 12) * 3600
end

local function eventOf(id: string): any
	for _, event in Events.EVENTS do
		if event.id == id then
			return event
		end
	end
	error(`no event {id}`)
end

local function firstDate(id: string, year: number): string
	local event = eventOf(id)
	for offset = 3760, 3761 do
		local y, m, d = Events.daysToGregorian(Events.firstDay(event, if event.hebrew then year + offset else year))
		if y == year then
			return string.format("%d-%02d-%02d", y, m, d)
		end
	end
	error(`no {id} in {year}`)
end

-- First daytime dates, one day after the sundown dates listed by hebcal.com and jewishvirtuallibrary.org.
local KNOWN: { [string]: { string } } = {
	TuBiShvat = { "2025-02-13", "2026-02-02", "2027-01-23", "2028-02-12", "2029-01-31", "2030-01-19" },
	Purim = { "2025-03-14", "2026-03-03", "2027-03-23", "2028-03-12", "2029-03-01", "2030-03-19" },
	Pesach = { "2025-04-13", "2026-04-02", "2027-04-22", "2028-04-11", "2029-03-31", "2030-04-18" },
	YomHaAtzmaut = { "2025-05-01", "2026-04-22", "2027-05-12", "2028-05-02", "2029-04-19", "2030-05-08" },
	Sukkot = { "2024-10-17", "2025-10-07", "2026-09-26", "2027-10-16", "2028-10-05", "2029-09-24", "2030-10-12" },
	Hanukkah = { "2024-12-26", "2025-12-15", "2026-12-05", "2027-12-25", "2028-12-13", "2029-12-02", "2030-12-21" },
}

test("computed dates match the published calendar", function()
	for id, dates in KNOWN do
		for _, date in dates do
			equal(firstDate(id, tonumber(string.sub(date, 1, 4)) :: number), date, id)
		end
	end
end)

test("the Hebrew year always has a legal length and never starts on Sunday, Wednesday or Friday", function()
	for year = 5700, 6000 do
		local start = Events.hebrewNewYear(year)
		local length = Events.hebrewNewYear(year + 1) - start
		local legal = if Events.isLeap(year) then { 383, 384, 385 } else { 353, 354, 355 }
		truthy(table.find(legal, length), `length of {year}: {length}`)
		falsy(table.find({ 0, 3, 5 }, Events.weekday(start)), `weekday of {year}`)
	end
end)

test("Gregorian conversion round trips", function()
	for days = -1000, 60000, 7 do
		local y, m, d = Events.daysToGregorian(days)
		equal(Events.gregorianToDays(y, m, d), days)
	end
end)

test("no event touches Yom Kippur or Tisha B'Av, and no two events overlap, for 100 years", function()
	for year = 2025, 2125 do
		local windows = {}
		for _, event in Events.EVENTS do
			table.insert(windows, Events.window(event, if event.hebrew then year + 3760 else year))
			table.insert(windows, Events.window(event, if event.hebrew then year + 3761 else year + 1))
		end
		table.sort(windows, function(a: any, b: any)
			return a.starts < b.starts
		end)
		for index = 2, #windows do
			truthy(windows[index].starts >= windows[index - 1].ends, `{windows[index - 1].key} runs into {windows[index].key}`)
		end
		local hebrew = year + 3760
		local solemn = { Events.hebrewToDays(hebrew, "Tishrei", 10), Events.hebrewNewYear(hebrew + 1) - 51 }
		for _, day in solemn do
			-- 9 Av moves to Sunday when it falls on Shabbat.
			local from, to = (day - 1) * DAY + 15 * 3600, (day + 2) * DAY
			for _, window in windows do
				truthy(window.ends <= from or window.starts >= to, `{window.key} near a solemn day in {year}`)
			end
		end
	end
end)

test("active and next around the edges of a window", function()
	local window = Events.window(eventOf("Hanukkah"), 5787)
	equal(window.starts, at(2026, 12, 4, 18))
	equal(window.ends, at(2026, 12, 13, 8))
	falsy(Events.active(window.starts - 1))
	equal((Events.active(window.starts) :: any).key, "Hanukkah:5787")
	equal((Events.active(window.ends - 1) :: any).key, "Hanukkah:5787")
	falsy(Events.active(window.ends))
	equal((Events.next(window.starts - 1) :: any).key, "Hanukkah:5787")
	equal((Events.next(window.starts) :: any).event.id, "TuBiShvat")
	for _, junk in { 0 / 0, math.huge, -math.huge, -5 } do
		falsy(Events.active(junk))
		falsy(Events.next(junk))
	end
end)

local START = Events.window(eventOf("Hanukkah"), 5787).starts

-- Digs until the day's cap on each of `days` event days.
local function play(draft: any, days: number, from: number?)
	for day = 0, days - 1 do
		for _ = 1, 60 do
			Events.record(draft, { swings = 10 }, START + ((from or 0) + day) * DAY + 60)
		end
	end
end

test("points stop at the daily cap and the player hears about it once", function()
	local draft = TestKit.profile()
	local capped = 0
	for _ = 1, 700 do
		local news = Events.record(draft, { swings = 1 }, START + 60)
		if news and news.capped then
			capped += 1
		end
	end
	equal(capped, 1)
	equal(Events.view(draft, START + 60).active.points, Events.DAILY_CAP)
end)

test("joining halfway through the shortest event still finishes the track", function()
	local shortest = math.huge
	for _, event in Events.EVENTS do
		shortest = math.min(shortest, event.days)
	end
	equal(shortest, 7)
	local draft = TestKit.profile()
	play(draft, 4, 3)
	equal(Events.view(draft, START + 7 * DAY).active.ready, #Events.STEPS)
end)

test("nothing is earned outside an event or from junk", function()
	local draft = TestKit.profile()
	falsy(Events.record(draft, { swings = 1 }, START - 60))
	for _, junk in TestKit.garbage do
		Events.record(draft, junk, START + 60)
		if junk ~= 1 and junk ~= 1.5 and junk ~= math.huge then
			Events.record(draft, { swings = junk, sellItems = junk, sellCoins = junk, sellFill = junk }, START + 60)
		end
	end
	equal(draft.season, nil)
end)

test("a step pays once, and the last step hands over the title once", function()
	local draft = TestKit.profile()
	play(draft, 4)
	local now = START + 4 * DAY
	local paid = 0
	for step = 1, #Events.STEPS do
		paid += Events.claim(draft, step, now).coins
		falsy(Events.claim(draft, step, now))
	end
	equal(draft.coins, paid)
	local granted = {}
	for _ = 1, 3 do
		Events.grantTitles(draft, function(_, id)
			table.insert(granted, id)
		end)
	end
	equal(granted, { "Lamplighter" })
end)

test("reached steps are paid when the event ends, once, even if the clock moves back", function()
	local draft = TestKit.profile({ rebirths = 1 })
	play(draft, 1)
	local after = START + 30 * DAY
	equal(#Events.settle(draft, START + DAY), 0, "still running")
	local results = Events.settle(draft, after)
	equal(#results, 1)
	local coins = draft.coins
	equal(coins, results[1].coins)
	truthy(coins > 0)
	equal(#Events.settle(draft, after), 0)
	draft.season = Events.sanitize(TestKit.copy(draft.season))
	equal(#Events.settle(draft, START - 90 * DAY), 0)
	falsy(Events.claim(draft, 1, START + DAY), "back inside the window")
	equal(draft.coins, coins)
end)

test("next year starts fresh", function()
	local draft = TestKit.profile()
	play(draft, 4)
	local later = Events.window(eventOf("Hanukkah"), 5788).starts + 60
	Events.record(draft, { swings = 1 }, later)
	equal(Events.view(draft, later).active.points, 1)
end)

test("sanitize survives garbage, and damage never pays a step twice", function()
	for _, junk in TestKit.garbage do
		equal(Events.sanitize(junk), Events.default())
		equal(Events.sanitize({ runs = junk }), Events.default())
		local saved = Events.sanitize({ runs = { ["Hanukkah:5787"] = { days = { 500, 500 }, paid = junk } } })
		equal(Events.sanitize(saved), saved)
	end
	local lost = TestKit.profile({ season = { runs = { ["Hanukkah:5787"] = { days = { 500 }, paid = "?" } } } })
	equal(#Events.settle(lost, START + 30 * DAY), 0)
	equal(Events.sanitize({ runs = { ["Nope:5787"] = { days = { 5 } }, Hanukkah = { days = { 5 } } } }), Events.default())
end)

test("asking for the active event on every swing is cheap", function()
	local began = os.clock()
	for index = 1, 100_000 do
		Events.active(START + index % 50)
	end
	truthy(os.clock() - began < 0.5)
end)

-- Service ---------------------------------------------------------------------

local function setup(profile: any): (any, any, any, any)
	local game = TestKit.game()
	game.clock = START + 4 * DAY
	local deps = game.deps(Events)
	local titles = {}
	deps.grantTitle = function(_: any, id: string)
		table.insert(titles, id)
	end
	return game, SeasonalEventsService.new(deps), game.player("Digger", profile), titles
end

test("service: claims pay once and refused claims never reach update", function()
	local profile = TestKit.profile()
	play(profile, 4)
	local game, service, player, titles = setup(profile)
	service.join(player)
	truthy(service.handle(player, { kind = "claimEventStep", step = 8 }))
	truthy(service.handle(player, { kind = "claimEventStep", step = 8 }))
	equal(game.profiles[player].coins, 2000)
	equal(titles, { "Lamplighter" })
	local updates = game.updates
	for _, junk in TestKit.garbage do
		falsy(service.handle(player, junk))
		if junk ~= 1 then
			truthy(service.handle(player, { kind = "claimEventStep", step = junk }))
		end
	end
	equal(game.updates, updates)
end)

test("service: a player online when the event ends is paid by tick, and an absent one on join", function()
	local profile = TestKit.profile()
	play(profile, 1)
	local game, service, player = setup(profile)
	service.join(player)
	service.tick()
	equal(game.profiles[player].coins, 0)
	game.clock = START + 20 * DAY
	service.tick()
	local coins = game.profiles[player].coins
	truthy(coins > 0)
	service.tick()
	service.leave(player)
	service.join(player)
	equal(game.profiles[player].coins, coins)

	local away, awayService, awayPlayer = setup(TestKit.copy(profile))
	away.clock = START + 200 * DAY
	awayService.join(awayPlayer)
	equal(away.profiles[awayPlayer].coins, coins)
end)

test("service: a missing profile is ignored", function()
	local _, service = setup(TestKit.profile())
	local stranger = { Name = "Stranger", UserId = 1 }
	service.join(stranger)
	truthy(service.handle(stranger, { kind = "claimEventStep", step = 1 }))
	service.tick()
	service.leave(stranger)
end)

-- For the doc: the game's fixed ranges against the real days of each holiday.
do
	local fixed = { Purim = { { 3, 1 }, { 3, 16 }, 1 }, Pesach = { { 4, 8 }, { 4, 22 }, 7 }, Hanukkah = { { 12, 14 }, { 12, 31 }, 8 } } :: any
	for id, range in fixed do
		for year = 2026, 2030 do
			local y, m, d = string.match(firstDate(id, year), "(%d+)-(%d+)-(%d+)")
			local first = Events.gregorianToDays(tonumber(y) :: number, tonumber(m) :: number, tonumber(d) :: number)
			local from = Events.gregorianToDays(year, range[1][1], range[1][2])
			local to = Events.gregorianToDays(year, range[2][1], range[2][2])
			local covered = 0
			for day = first, first + range[3] - 1 do
				covered += if day >= from and day <= to then 1 else 0
			end
			print(`FIXED {id} {year}: first day {m}-{d}, {covered} of {range[3]} days covered`)
		end
	end
end

TestKit.finish("SeasonalEvents")
