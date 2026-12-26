local str = require('core.utils.str')
local object = require('core.utils.object')
local Buffer = require('core.editor.Buffer')

local script = {}

local DEFAULT_TIMEOUT_MS = 10000
local DEFAULT_CALLER = '_default'
local RUNNER = debug.getinfo(1, 'S').short_src

local sandboxes = {}

function script._render(values, count)
  local out = {}

  for i = 1, count do
    out[i] = type(values[i]) == 'string' and values[i] or object.inspect(values[i])
  end

  return table.concat(out, '\n')
end

function script._pack(...)
  return { count = select('#', ...), values = { ... } }
end

function script._notify_error(sandbox, what, err)
  local message = string.format('%s failed and was disabled: %s', what, tostring(err))

  sandbox.errors[#sandbox.errors + 1] = message
  vim.schedule(function()
    vim.notify('Agent script: ' .. message, vim.log.levels.WARN)
  end)
end

function script._guard(sandbox, what, fn, disable, on_fail)
  if type(fn) ~= 'function' then return fn end

  local dead = false
  local gen = sandbox.generation

  return function(...)
    if dead or gen ~= sandbox.generation then return on_fail end

    local ok, result = pcall(fn, ...)
    if ok then return result end

    dead = true
    if gen == sandbox.generation then script._notify_error(sandbox, what, result) end

    if disable then pcall(disable) end

    return on_fail
  end
end

function script._track(sandbox, kind, value)
  sandbox.created[#sandbox.created + 1] = { kind = kind, value = value }

  return value
end

function script._wrap_table(base, overrides)
  return setmetatable(overrides, { __index = base })
end

function script._wrap_timer(sandbox, timer)
  script._track(sandbox, 'timer', timer)

  return setmetatable({}, {
    __index = function(_, key)
      if key == 'start' then
        return function(_, timeout, rep, callback)
          return timer:start(
            timeout,
            rep,
            vim.schedule_wrap(script._guard(sandbox, 'a timer', callback, function()
              timer:stop()
              if not timer:is_closing() then timer:close() end
            end))
          )
        end
      end

      local value = timer[key]

      if type(value) ~= 'function' then return value end

      return function(_, ...)
        return value(timer, ...)
      end
    end,
  })
end

function script._build_vim(sandbox)
  local api = script._wrap_table(vim.api, {
    nvim_create_autocmd = function(event, opts)
      local id

      opts = object.deep_copy(opts or {})
      opts.callback = script._guard(sandbox, 'an autocmd (' .. object.inspect(event) .. ')', opts.callback, function()
        vim.api.nvim_del_autocmd(id)
      end)
      id = vim.api.nvim_create_autocmd(event, opts)

      return script._track(sandbox, 'autocmd', id)
    end,

    nvim_create_augroup = function(name, opts)
      return script._track(sandbox, 'augroup', vim.api.nvim_create_augroup(name, opts))
    end,

    nvim_create_namespace = function(name)
      return script._track(sandbox, 'namespace', vim.api.nvim_create_namespace(name))
    end,

    nvim_set_decoration_provider = function(ns, callbacks)
      local wrapped = {}

      for key, fn in pairs(callbacks) do
        wrapped[key] = script._guard(sandbox, 'a decoration provider (' .. key .. ')', fn, function()
          vim.api.nvim_set_decoration_provider(ns, {})
        end, false)
      end

      local result = vim.api.nvim_set_decoration_provider(ns, wrapped)
      script._track(sandbox, 'decoration', ns)

      return result
    end,

    nvim_buf_attach = function(buf, send_buffer, callbacks)
      local token = { detached = false }
      local wrapped = {}

      for key, fn in pairs(callbacks or {}) do
        wrapped[key] = script._guard(sandbox, 'a buffer attachment (' .. key .. ')', function(...)
          if token.detached then return true end
          return fn(...)
        end, nil, true)
      end

      local attached = vim.api.nvim_buf_attach(buf, send_buffer, wrapped)
      if attached then script._track(sandbox, 'buf_attach', token) end

      return attached
    end,

    nvim_open_win = function(buf, enter, config)
      return script._track(sandbox, 'window', vim.api.nvim_open_win(buf, enter, config))
    end,

    nvim_create_user_command = function(name, command, opts)
      local result =
        vim.api.nvim_create_user_command(name, script._guard(sandbox, 'the :' .. name .. ' command', command), opts)
      script._track(sandbox, 'command', name)

      return result
    end,
  })

  local keymap = script._wrap_table(vim.keymap, {
    set = function(mode, lhs, rhs, opts)
      local buffer = opts and opts.buffer
      if buffer == true or buffer == 0 then buffer = Buffer.current_number() end

      local result = vim.keymap.set(mode, lhs, script._guard(sandbox, 'the ' .. lhs .. ' mapping', rhs), opts)
      script._track(sandbox, 'keymap', { mode = mode, lhs = lhs, buffer = buffer })

      return result
    end,
  })

  local uv = script._wrap_table(vim.uv, {
    new_timer = function()
      return script._wrap_timer(sandbox, vim.uv.new_timer())
    end,
  })

  return script._wrap_table(vim, {
    api = api,
    keymap = keymap,
    uv = uv,
    loop = uv,
    defer_fn = function(fn, timeout)
      return script._track(sandbox, 'timer', vim.defer_fn(script._guard(sandbox, 'a deferred function', fn), timeout))
    end,
  })
end

function script._format_traceback(err)
  local out = {}

  for _, line in ipairs(str.split(debug.traceback(tostring(err), 2), '\n', { plain = true })) do
    if line:find('in function \'xpcall\'', 1, true) then break end

    if not line:find(RUNNER, 1, true) and not line:find('[C]: in function \'error\'', 1, true) then
      out[#out + 1] = line
    end
  end

  return table.concat(out, '\n')
end

function script._take_errors(sandbox)
  if #sandbox.errors == 0 then return nil end

  local note = 'Earlier script callbacks failed and were disabled:\n- ' .. table.concat(sandbox.errors, '\n- ')

  sandbox.errors = {}

  return note
end

function script._resolve_caller(caller)
  return type(caller) == 'string' and caller ~= '' and caller or DEFAULT_CALLER
end

function script._reset_sandbox(sandbox)
  sandbox.generation = sandbox.generation + 1
  sandbox.created = {}
  sandbox.errors = {}
  sandbox.scratch = setmetatable({ vim = script._build_vim(sandbox) }, { __index = _G })
end

function script._get_sandbox(caller)
  local key = script._resolve_caller(caller)
  local sandbox = sandboxes[key]

  if not sandbox then
    sandbox = { generation = 0, created = {}, errors = {} }
    script._reset_sandbox(sandbox)
    sandboxes[key] = sandbox
  end

  return sandbox
end

function script.run(code, timeout_ms, caller)
  local sandbox = script._get_sandbox(caller)
  local note = script._take_errors(sandbox)
  local chunk, err = loadstring(code, '=script')

  if not chunk then error((note and (note .. '\n\n') or '') .. 'syntax error: ' .. err, 0) end

  local printed = { note }
  local timeout = timeout_ms or DEFAULT_TIMEOUT_MS
  local deadline = vim.uv.hrtime() + timeout * 1e6

  setfenv(chunk, sandbox.scratch)
  rawset(sandbox.scratch, 'print', function(...)
    printed[#printed + 1] = script._render({ ... }, select('#', ...))
  end)

  jit.off(chunk, true)
  debug.sethook(function()
    if vim.uv.hrtime() > deadline then error(string.format('script timed out after %d ms', timeout), 0) end
  end, '', 10000)

  local packed = script._pack(xpcall(chunk, script._format_traceback))
  local count, results = packed.count, packed.values

  debug.sethook()
  rawset(sandbox.scratch, 'print', nil)

  if not results[1] then error((note and (note .. '\n\n') or '') .. results[2], 0) end

  local returned = script._render({ unpack(results, 2, count) }, count - 1)

  if returned ~= '' then printed[#printed + 1] = returned end

  return table.concat(printed, '\n')
end

local CLEAR = {
  autocmd = vim.api.nvim_del_autocmd,
  augroup = vim.api.nvim_del_augroup_by_id,
  buf_attach = function(token)
    token.detached = true
  end,
  window = function(win)
    vim.api.nvim_win_close(win, true)
  end,
  command = vim.api.nvim_del_user_command,
  keymap = function(map)
    vim.keymap.del(map.mode, map.lhs, { buffer = map.buffer })
  end,
  timer = function(timer)
    timer:stop()
    timer:close()
  end,
  decoration = function(ns)
    vim.api.nvim_set_decoration_provider(ns, {})
  end,
  namespace = function(ns)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end,
}

function script.reset(caller)
  if caller ~= nil then
    local key = script._resolve_caller(caller)
    if sandboxes[key] then script._reset_sandbox(sandboxes[key]) end
    return
  end

  for _, sandbox in pairs(sandboxes) do
    script._reset_sandbox(sandbox)
  end
  sandboxes = {}
end

function script._clear_sandbox(sandbox)
  local removed = 0

  for i = #sandbox.created, 1, -1 do
    local item = sandbox.created[i]

    if pcall(CLEAR[item.kind], item.value) then removed = removed + 1 end
  end

  script._reset_sandbox(sandbox)

  return removed
end

function script.clear(caller)
  if caller ~= nil then
    local key = script._resolve_caller(caller)
    local sandbox = sandboxes[key]
    if not sandbox then return 0 end
    local removed = script._clear_sandbox(sandbox)
    sandboxes[key] = nil
    return removed
  end

  local removed = 0
  for _, sandbox in pairs(sandboxes) do
    removed = removed + script._clear_sandbox(sandbox)
  end
  sandboxes = {}

  return removed
end

return script
