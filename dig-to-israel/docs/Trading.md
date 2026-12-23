# Trading

Two players on the same server swap pets, hats and gear packs. Coins and tools can never be traded, and the game can block more, such as items bought with Robux.

1. One asks, the other accepts within 30 seconds. Requests can be switched off, and a "no" stops that player asking again for a minute.
2. Both put in up to 8 kinds of item. Any change clears both locks and starts a 3-second wait, so nobody can swap an item at the last moment.
3. Both lock, then both confirm. An equipped item can only be traded with a spare.

## Why items can't be copied or lost

Two profiles can't be saved in one go, so each trade leaves a receipt in both:

1. **Hold:** items leave both bags and are parked in the receipts.
2. **Save** both profiles. If either save fails, both get their items back.
3. **Pay** both, one straight after the other with nothing in between.
4. **Settle:** save again, and drop a receipt only once the other half is known to be saved.

If a server dies in between, the receipts are compared the next time the two meet, and the trade is finished or undone.

The tests restart the game from every save point of a trade and always end with it fully done or fully undone. Another runs 15,000 random and hostile clicks with failing saves, over 270 finished trades, and counts every item after each click.

**What remains:** after a crash at the wrong moment, items can stay parked until both players are on the same server again. If one never returns, a person must decide with `hub.service("Trading").resolveHeld(player, id, wentThrough)`. A wrong answer there copies or loses the items, so look at both profiles first.

## Before switching it on

- Roblox decides per player whether items bought with Robux, or with coins, may be traded: the `IsPaidItemTradingAllowed` flag. Players without it must not be able to trade ([paid random items policy](https://create.roblox.com/docs/production/monetization/paid-random-items), read December 2026). Eggs and crates are bought with coins, so the wiring below checks it for everyone.
- Read the rest of that policy too, and decide whether items that came straight from Robux stay untradable.
- Two accounts of one person can trade freely. That is normal, but it makes gifts to a main account easy.

## Saved field: `trades`

`off` (requests switched off), `open` (parked items) and `done` (receipts). Older game code that drops this field would lose parked items.

## Wiring

Add the part `Trading = part("Trading", "TradingService")` and these fields to the hub's table. Without `canTrade` nobody can trade.

```lua
canTrade = function(player) -- must not yield: it is asked again in the middle of a trade
	return mayTrade[player] == true
		and DataService.isPersistent(player) -- assumed: true only when this session's saves reach the cloud
end,
tradable = function(itemKey, profile) -- optional
	return not RobuxItems[itemKey]
end,
```

Fill `mayTrade` when a player joins, and clear it when they leave. If the lookup fails, trading stays off for them:

```lua
task.spawn(function()
	local ok, policy = pcall(PolicyService.GetPolicyInfoForPlayerAsync, PolicyService, player)
	if ok and player.Parent then
		mayTrade[player] = policy.IsPaidItemTradingAllowed == true
	end
end)
```

`DataService.save` must return true **only after a real cloud write**. The whole design rests on that. `hub.leave` must run before the last save.

- Actions, all with `kind = "trade"`: `op = "request"` (`target` user id), `"requests"` (`on`), and with the trade's `id`: `"accept"`, `"offer"` (`items`), `"lock"`, `"confirm"`, `"cancel"`. Send `rev` from the last trade message along, so a click on an outdated screen is refused.
- Feedback `trade`: the whole table for one player: `phase`, `rev`, both offers, locks, confirms, `lockAt`, `expiresAt` and `youGetNothing` for a warning.
- Snapshot `systems.trades`: whether requests are off, and trades that still wait.
