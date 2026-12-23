--!strict
-- Equip requests, unlock messages and the overhead title line. Rules live in src/shared/Titles.
local TitlesService = {}

function TitlesService.new(deps: any): any
	local Titles = deps.rules
	local present: ((player: any, display: any) -> ())? = deps.present
	local service = {}

	-- Title text now overhead, or false for none. No entry until the player has joined.
	local shown: { [any]: string | false } = {}

	-- Presents the title only when it differs from what is already overhead.
	local function refresh(player: any)
		local before = shown[player]
		if before == nil then
			return
		end
		local display = Titles.display(deps.read(player))
		local after: string | false = if display then display.text else false
		if after ~= before then
			shown[player] = after
			if present then
				present(player, display)
			end
		end
	end

	function service.announce(player: any, result: any)
		if type(result) ~= "table" or type(result.new) ~= "table" then
			return
		end
		local ids, names = {}, {}
		for _, id in result.new do
			local title = Titles.find(id)
			if title then
				table.insert(ids, title.id)
				table.insert(names, title.name)
			end
		end
		-- The title everyone starts with is not news.
		if #ids == 0 or (#ids == 1 and ids[1] == "NewDigger") then
			return
		end
		if #ids == 1 then
			deps.toast(player, `New title: {names[1]}! Wear it from your Titles.`)
		else
			deps.toast(player, `You earned {#ids} new titles! Pick one to wear.`)
		end
		deps.feedback(player, { kind = "titleUnlocked", titles = ids })
	end

	function service.join(player: any)
		if shown[player] ~= nil then
			refresh(player)
			return
		end
		local loaded = false
		local result: any = nil
		deps.update(player, function(draft: any)
			loaded = true
			draft.titles = Titles.sanitize(draft.titles)
			result = Titles.record(draft, nil, deps.now())
		end)
		if not loaded then
			return
		end
		local display = Titles.display(deps.read(player))
		shown[player] = if display then display.text else false
		if present then
			present(player, display)
		end
		service.announce(player, result)
	end

	function service.leave(player: any)
		shown[player] = nil
	end

	function service.handle(player: any, payload: any): boolean
		if type(payload) ~= "table" then
			return false
		end
		if payload.kind == "equipTitle" then
			-- Unknown ids stop here, so junk never costs a profile copy.
			local title = Titles.find(payload.title)
			if title then
				local loaded, equipped = false, false
				deps.update(player, function(draft: any)
					loaded = true
					equipped = Titles.equip(draft, title.id)
				end)
				if loaded and not equipped then
					deps.toast(player, `Not yours yet! {title.how}`)
				end
				refresh(player)
			end
			return true
		elseif payload.kind == "unequipTitle" then
			deps.update(player, function(draft: any)
				Titles.unequip(draft)
			end)
			refresh(player)
			return true
		end
		return false
	end

	return service
end

return TitlesService
