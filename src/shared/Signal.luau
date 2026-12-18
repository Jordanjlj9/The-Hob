--[[
	Signal  (ReplicatedStorage.Shared.Signal)

	Minimal in-VM event used for server service <-> service communication
	(e.g. ClosetAmbush.EmptyClosetResolved -> GameModeService story objectives).

		local s = Signal.new()
		local conn = s:Connect(function(a, b) end)
		s:Fire(1, 2)
		conn:Disconnect()
]]

local Signal = {}
Signal.__index = Signal

export type Connection = { Connected: boolean, Disconnect: (Connection) -> () }

function Signal.new()
	return setmetatable({ _handlers = {} }, Signal)
end

function Signal:Connect(fn: (...any) -> ())
	local connection
	connection = {
		Connected = true,
		Disconnect = function(self)
			if not self.Connected then
				return
			end
			self.Connected = false
			local index = table.find(connection._owner._handlers, connection)
			if index then
				table.remove(connection._owner._handlers, index)
			end
		end,
		_fn = fn,
		_owner = self,
	}
	table.insert(self._handlers, connection)
	return connection
end

function Signal:Once(fn: (...any) -> ())
	local connection
	connection = self:Connect(function(...)
		connection:Disconnect()
		fn(...)
	end)
	return connection
end

function Signal:Fire(...)
	-- Snapshot so handlers may disconnect while firing.
	local snapshot = table.clone(self._handlers)
	for _, connection in snapshot do
		if connection.Connected then
			task.spawn(connection._fn, ...)
		end
	end
end

function Signal:Wait()
	local thread = coroutine.running()
	self:Once(function(...)
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

return Signal
