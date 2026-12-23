# Seasonal events

Digging and selling during an event earns its points: 1 per swing, 10 per full bag sold, at most 500 a day. Eight steps pay 6,500 coins in total at rebirth 0. The full track needs 2,000 points, so any four good days are enough. Missing a day costs nothing, and reached steps are paid out later if a player forgets to claim. Finishing gives a title.

| Event | Starts | Days | Title |
|---|---|---|---|
| Hanukkah | 25 Kislev | 8 | Lamplighter |
| Tu BiShvat | 15 Shvat | 7 | Tree Planter |
| Purim | 14 Adar (Adar II in leap years) | 7 | Merrymaker |
| Pesach | 15 Nisan | 8 | Wayfarer of Spring |
| Yom HaAtzmaut | 5 Iyar, with the official shifts | 7 | Blue and White |
| Summer Dig Festival | 17 August | 14 | Summer Digger |
| Sukkot | 15 Tishrei | 7 | Sukkah Builder |

Jewish days start at sundown, so an event opens at 18:00 UTC the evening before and closes at 08:00 UTC after its last day. Checked for 100 years: no two events overlap, and none touches Yom Kippur or Tisha B'Av.

## The game's current holiday dates miss the holidays

The notes give fixed calendar dates for the existing bonuses. The Hebrew calendar moves, so many years fall outside them:

| Year | Hanukkah, first day | Covered | Pesach, first day | Covered | Purim | Covered |
|---|---|---|---|---|---|---|
| 2026 | 5 Dec | 0 of 8 days | 2 Apr | 1 of 7 | 3 Mar | yes |
| 2027 | 25 Dec | 7 of 8 | 22 Apr | 1 of 7 | 23 Mar | no |
| 2028 | 13 Dec | 7 of 8 | 11 Apr | 7 of 7 | 12 Mar | yes |
| 2029 | 2 Dec | 0 of 8 | 31 Mar | 0 of 7 | 1 Mar | yes |
| 2030 | 21 Dec | 8 of 8 | 18 Apr | 5 of 7 | 19 Mar | no |

The notes give no end date for Hanukkah; 31 December was assumed. To fix the old bonuses, ask this module instead: `local window = SeasonalEvents.active(os.time())`, then compare `window.event.id` with `"Hanukkah"`, `"Purim"` or `"Pesach"`.

## Saved field: `season`

One entry per event and year, with points per day, paid steps and the title. Old entries are paid out and cleaned up.

## Wiring

The hub covers it. Facts used: `swings`, `sellFill`. Without `sellFill` only swings count.

- Action: `{ kind = "claimEventStep", step = 1 }`.
- Snapshot `systems.season`: `active` (name, points, today, `dailyCap`, `endsAt`, `ready`, `steps`) and `next` (name, `startsAt`).
- Feedback: `eventStep`, `eventClaim`, `eventEnded`.
- A greeting toast shows when a player joins during an event.

## Sources

Dates are calculated from the calendar's rules. The tests compare them with [hebcal.com](https://www.hebcal.com/holidays/) and the [Jewish Virtual Library](https://www.jewishvirtuallibrary.org/dates-of-upcoming-holidays-2) for autumn 2024 to 2030. Have someone who keeps the holidays read the names and greetings.
