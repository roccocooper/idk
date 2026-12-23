--!strict
-- Server layer for the collection book. Not Roblox's CollectionService.
local CollectionIndexService = {}

-- Optional extra dep: grantTitle(draft, titleId), called inside our own update.
function CollectionIndexService.new(deps: any): any
	local rules = deps.rules
	local grantTitle: ((draft: any, titleId: string) -> ())? = deps.grantTitle
	local service = {}

	-- Must be safe to repeat: it also runs on every join, for players who finished before titles existed.
	local function grantIfComplete(draft: any): boolean
		if grantTitle and rules.allClaimed(draft) then
			grantTitle(draft, rules.TITLE)
			return true
		end
		return false
	end

	function service.announce(player: any, finds: any)
		if type(finds) ~= "table" then
			return
		end
		if #finds.pages == 1 then
			deps.toast(player, `{rules.findPage(finds.pages[1]).name} page complete! Your reward is in the collection book.`)
		elseif #finds.pages > 1 then
			deps.toast(player, `{#finds.pages} pages complete! Your rewards are in the collection book.`)
		elseif #finds.new == 1 then
			deps.toast(player, `New in your collection book: {rules.displayName(finds.new[1])}!`)
		elseif #finds.new > 1 then
			deps.toast(player, `{#finds.new} new finds in your collection book!`)
		end
	end

	function service.join(player: any)
		local finds: any = nil
		deps.update(player, function(draft: any)
			finds = rules.scan(draft)
			grantIfComplete(draft)
		end)
		service.announce(player, finds)
	end

	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" or payload.kind ~= "claimCollectionPage" then
			return false
		end
		local pageId = payload.page
		local profile = deps.read(player)
		if not profile or not rules.canClaim(profile, pageId) then
			return true
		end
		local coins: number? = nil
		local titled = false
		deps.update(player, function(draft: any)
			coins = rules.claim(draft, pageId)
			if coins then
				titled = grantIfComplete(draft)
			end
		end)
		if coins then
			local paid = string.format("%d", coins)
			local text = if titled
				then `Every page claimed! +{paid} coins and the {rules.TITLE} title!`
				else `{rules.findPage(pageId).name} page claimed! +{paid} coins!`
			deps.toast(player, text)
			deps.feedback(player, { kind = "collectionPage", page = pageId, coins = coins })
		end
		return true
	end

	return service
end

return CollectionIndexService
