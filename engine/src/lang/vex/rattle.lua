local Rattle = {}
Rattle.__index = Rattle
local injected = "__VEX_RATTLE_FAULT__"

function Rattle:choose(label, limit)
	if limit <= 1 or self.seed == 1 then
		return 1
	end
	self.random = self.random * 48271 % 2147483647
	self.choice = self.choice + 1
	local pick = self.replay and (self.replay[self.choice] or 1) or 1 + self.random % limit
	if pick > limit then
		pick = 1
	end
	if pick ~= 1 then
		self.decisions[self.choice] = pick
		self.trace[#self.trace + 1] = label .. self.choice .. "=" .. pick
	end
	return pick
end

function Rattle:check()
	for _, store in ipairs(self.stores) do
		if store["$check"] then
			store["$check"]()
		end
	end
end

function Rattle:enqueue(ms, callback)
	local item = { at = self.clock + math.max(ms, 0), run = callback }
	self.queue[#self.queue + 1] = item
	return function()
		item.cancelled = true
	end
end

function Rattle:drain(done)
	while #self.queue > 0 and not (done and done()) do
		self.steps = self.steps + 1
		assert(self.steps <= 10000, "virtual scheduler exceeded 10000 steps")
		local due, ready = math.huge, {}
		for i, item in ipairs(self.queue) do
			if item.at < due then
				due, ready = item.at, {}
			end
			if item.at == due then
				ready[#ready + 1] = i
			end
		end
		self.clock = due
		local item = table.remove(self.queue, ready[self:choose("ready", #ready)])
		if not item.cancelled then
			for _, store in ipairs(self.stores) do
				if store._mounted and self:choose("lifecycle", 12) == 12 then
					self.disrupted = true
					store.unmount()
					self:check()
					store.mount()
					self:check()
				end
			end
			item.run()
			self:check()
		end
	end
end

function Rattle:install(mod)
	local rt = assert(mod.__async)
	local names = {}
	for name, value in pairs(mod) do
		if type(value) == "table" and value._mounted ~= nil and value.subscribe then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	for _, name in ipairs(names) do
		self.stores[#self.stores + 1] = mod[name]
	end
	if mod.__rt then
		local create = mod.__rt.create_store
		mod.__rt.create_store = function(...)
			local store = create(...)
			self.stores[#self.stores + 1] = store
			return store
		end
	end
	rt.install_host({
		schedule = function(cb)
			self:enqueue(0, cb)
		end,
		defer_ms = function(ms, cb)
			return self:enqueue(ms, cb)
		end,
		wait = function(done)
			self:drain(done)
		end,
	})
	local submit = rt.submit_action
	rt.submit_action = function(action, thunk, error_only)
		local task = submit(action, thunk, error_only)
		if self:choose("duplicate", 8) == 8 then
			self.disrupted = true
			submit(action, thunk, error_only)
		end
		return task
	end
	local value, pair = rt.await_val, rt.await_pair
	rt.await_val = function(task)
		self.awaits = self.awaits + 1
		if self.fault == self.awaits then
			self.injected = true
			rt.cancel_task(task)
			error(injected, 0)
		end
		return value(task)
	end
	rt.await_pair = function(task)
		self.awaits = self.awaits + 1
		if self.fault == self.awaits then
			self.injected = true
			rt.cancel_task(task)
			return nil, { message = injected }
		end
		return pair(task)
	end
end

function Rattle:execute()
	local module = self.chunk()
	self:install(module.__vex_module)
	local ok, err = pcall(module.__vex_tests[self.index].fn)
	self:check()
	self:drain()
	self:check()
	if not ok then
		if self.injected and err == injected then
			return
		end
		if self.disrupted and err == "async task was cancelled" then
			return
		end
		error(err, 0)
	end
end

function Rattle.trial(config, seed, fault, replay)
	local state = setmetatable({
		chunk = config.chunk,
		index = config.index,
		seed = seed,
		random = seed,
		fault = fault,
		replay = replay,
		decisions = {},
		trace = {},
		choice = 0,
		clock = 0,
		steps = 0,
		awaits = 0,
		stores = {},
		queue = {},
	}, Rattle)
	local ok, err = pcall(state.execute, state)
	config.teardown()
	if not ok then
		state.failure = tostring(err)
	end
	return state
end

function Rattle.verify(config, seed, fault)
	local state = Rattle.trial(config, seed, fault)
	if not state.failure then
		return state
	end
	local reduced
	repeat
		reduced = false
		local choices = state.decisions
		for i = state.choice, 1, -1 do
			if choices[i] then
				local saved = choices[i]
				choices[i] = nil
				local trial = Rattle.trial(config, seed, fault, choices)
				if trial.failure == state.failure and #trial.trace < #state.trace then
					state = trial
					reduced = true
				else
					choices[i] = saved
				end
			end
		end
	until not reduced
	local detail = fault and (" fault@await" .. fault) or ""
	error(
		("replay --rattle-seed %d%s step=%d trace=[%s] %s"):format(
			seed,
			detail,
			state.steps,
			table.concat(state.trace, ","),
			state.failure
		),
		0
	)
end

function Rattle.run(chunk, index, first, count, teardown)
	local config = { chunk = chunk, index = index, teardown = teardown }
	local probes = 0
	for seed = first, first + count - 1 do
		local state = Rattle.verify(config, seed)
		for point = 1, state.awaits do
			Rattle.verify(config, seed, point)
			probes = probes + 1
		end
	end
	return ("seeds=%d..%d fault-probes=%d"):format(first, first + count - 1, probes)
end
