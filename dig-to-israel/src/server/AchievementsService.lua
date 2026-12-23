--!strict
-- Server layer for lifetime achievements: see docs/Achievements.md.
local AchievementsService = {}

local ACTION = "claimAchievement"

function AchievementsService.new(deps: any): any
	local rules = deps.rules
	local grantTitle: ((draft: any, titleId: string) -> ())? = deps.grantTitle
	local service = {}

	-- Creates or repairs the saved field and hands out titles missed earlier. Says nothing.
	function service.join(player: any)
		deps.update(player, function(draft: any)
			rules.record(draft, {}, deps.now())
			if grantTitle then
				for _, title in rules.titles(draft) do
					grantTitle(draft, title)
				end
			end
		end)
	end

	-- `result` is what record returned.
	function service.announce(player: any, result: any)
		if not result or #result.reached == 0 then
			return
		end
		local reached = result.reached
		if #reached == 1 then
			deps.toast(player, `{reached[1].name} {reached[1].tier} done! Your coins are ready.`)
		else
			deps.toast(player, `Wow, {#reached} goals done! Your coins are ready.`)
		end
		deps.feedback(player, { kind = "achievementReached", reached = reached })
	end

	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" or payload.kind ~= ACTION then
			return false
		end
		local profile = deps.read(player)
		if not profile or not rules.canClaim(profile, payload.track, payload.tier) then
			return true -- no update, so spam costs no snapshot
		end
		local paid: any = nil
		deps.update(player, function(draft: any)
			paid = rules.claim(draft, payload.track, payload.tier)
			if paid and paid.title and grantTitle then
				grantTitle(draft, paid.title)
			end
		end)
		if paid then
			deps.toast(player, `{paid.name} {paid.tier}: +{paid.coins} coins!`)
			deps.feedback(player, {
				kind = "achievementClaimed", track = paid.track, tier = paid.tier, coins = paid.coins, title = paid.title,
			})
		end
		return true
	end

	return service
end

return AchievementsService
