--!strict
-- Announces finds and pays museum prizes. The find roll itself is Treasures.record, inside the dig update.
local TreasuresService = {}

-- deps: the CONTRACT.md table, plus optional grantTitle(draft, titleId), called inside the claim update.
function TreasuresService.new(deps: any): any
	local rules = deps.rules
	local grantTitle: ((draft: any, titleId: string) -> ())? = deps.grantTitle
	local service = {}

	function service.announce(player: any, result: any)
		if type(result) ~= "table" or type(result.id) ~= "string" then
			return
		end
		deps.feedback(player, {
			kind = "treasure",
			id = result.id,
			name = result.name,
			fact = result.fact,
			layer = result.layer,
			isNew = result.isNew,
			coins = result.coins,
			setFound = result.setFound,
			setTotal = result.setTotal,
			setDone = result.setDone,
			allDone = result.allDone,
		})
		if result.isNew then
			deps.toast(player, `New find: {result.name}! It's in your museum.`)
		else
			deps.toast(player, `Another {result.name}! +{result.coins} coins`)
		end
		if result.allDone then
			deps.toast(player, "You filled the whole museum! Your prizes are ready.")
		elseif result.setDone then
			deps.toast(player, `{result.layerName} shelf complete! Your prize is ready.`)
		end
	end

	-- Hands out the title to players who earned it before there were titles.
	function service.join(player: any)
		local profile = deps.read(player)
		local grant = grantTitle
		if grant and profile and rules.claimStatus(profile, rules.ALL) == "claimed" then
			deps.update(player, function(draft: any)
				grant(draft, rules.TITLE)
			end)
		end
	end

	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" or payload.kind ~= "claimTreasureSet" then
			return false
		end
		local set = payload.set
		local profile = deps.read(player)
		if type(profile) ~= "table" then
			return true
		end
		-- An early look, so a spammed button does not cause a State push each time.
		local status = rules.claimStatus(profile, set)
		if status == "missing" then
			deps.toast(player, "Keep digging! This one still has empty spots.")
		end
		if status ~= "ready" then
			return true
		end

		local claimed: any = nil
		deps.update(player, function(draft: any)
			claimed = rules.claim(draft, set)
			if claimed and claimed.title and grantTitle then
				grantTitle(draft, claimed.title)
			end
		end)
		if claimed then
			deps.feedback(player, { kind = "treasureSet", set = claimed.set, coins = claimed.coins, title = claimed.title })
			deps.toast(player, `{claimed.name} prize: +{claimed.coins} coins!`)
		end
		return true
	end

	return service
end

return TreasuresService
