--[[
	Services  (ServerScriptService.Server.Lib.Services)

	Tiny service locator so independent *.server.luau Scripts can call each
	other without load-order races. ModuleScripts are cached per VM, so every
	server Script that requires this gets the same registry.

		-- in ClosetAmbushService.server.luau
		Services.register("ClosetAmbush", ClosetAmbush)

		-- anywhere else (yields until registered, optional timeout)
		local ClosetAmbush = Services.get("ClosetAmbush")
		local maybe = Services.try("HobAI") -- non-yielding
]]

local Services = {}

local registry: { [string]: any } = {}
local waiting: { [string]: { thread } } = {}

function Services.register(name: string, api: any)
	assert(registry[name] == nil, `Service {name} registered twice`)
	registry[name] = api
	local threads = waiting[name]
	waiting[name] = nil
	if threads then
		for _, thread in threads do
			task.spawn(thread, api)
		end
	end
	return api
end

function Services.try(name: string): any?
	return registry[name]
end

function Services.get(name: string, timeout: number?): any?
	local api = registry[name]
	if api then
		return api
	end
	local thread = coroutine.running()
	waiting[name] = waiting[name] or {}
	table.insert(waiting[name], thread)
	if timeout then
		task.delay(timeout, function()
			local list = waiting[name]
			local index = list and table.find(list, thread)
			if index then
				table.remove(list, index)
				warn(`[Services] Timed out waiting for {name}`)
				task.spawn(thread, nil)
			end
		end)
	end
	return coroutine.yield()
end

return Services
