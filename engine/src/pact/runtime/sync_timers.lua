return function()
  local vim = _G.vim

  local function close_entry(entry)
    if not entry or not entry.handle then return end
    pcall(entry.handle.stop, entry.handle)
    if not entry.handle:is_closing() then pcall(entry.handle.close, entry.handle) end
    entry.handle = nil
  end

  local function sync_timers(handle, specs)
    local active = handle._timers
    if handle.unmounted or not specs or #specs == 0 then
      if active then
        for id, entry in pairs(active) do
          close_entry(entry)
          active[id] = nil
        end
      end
      return
    end

    if not active then
      active = {}
      handle._timers = active
    end

    local keep = {}
    for i = 1, #specs do
      local spec = specs[i]
      local delay = math.floor(tonumber(spec.delay) or 0)
      if spec.active ~= false and delay > 0 then
        keep[spec.id] = true
        local entry = active[spec.id]
        if entry then
          entry.callback = spec.callback
          if entry.mode ~= spec.mode or entry.delay ~= delay then
            close_entry(entry)
            entry = nil
          end
        end
        if not entry then
          local uv_timer = vim.uv.new_timer()
          entry = {
            handle = uv_timer,
            mode = spec.mode,
            delay = delay,
            callback = spec.callback,
            fired = false,
          }
          active[spec.id] = entry
          local repeat_ms = spec.mode == 'every' and delay or 0
          uv_timer:start(delay, repeat_ms, function()
            vim.schedule(function()
              if handle.unmounted or active[spec.id] ~= entry then return end
              if entry.mode == 'after' then
                entry.fired = true
                close_entry(entry)
              end
              if type(entry.callback) == 'function' then entry.callback() end
            end)
          end)
        end
      end
    end

    for id, entry in pairs(active) do
      if not keep[id] then
        close_entry(entry)
        active[id] = nil
      end
    end
  end

  return { sync_timers = sync_timers }
end
