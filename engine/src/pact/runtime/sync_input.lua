return function()
  local vim = _G.vim
  local ns = vim.api.nvim_create_namespace('pact.input.chrome')

  local function close_input(handle)
    local entry = handle._input
    handle._input = nil
    handle.input_buf = nil
    handle.input_win = nil
    if not entry then return end
    if entry.augroup then pcall(vim.api.nvim_create_augroup, entry.augroup, { clear = true }) end
    if entry.win and vim.api.nvim_win_is_valid(entry.win) then pcall(vim.api.nvim_win_close, entry.win, true) end
    if entry.buf and vim.api.nvim_buf_is_valid(entry.buf) then
      pcall(vim.api.nvim_buf_delete, entry.buf, { force = true })
    end
  end

  local function paint_chrome(entry)
    if not entry.buf or not vim.api.nvim_buf_is_valid(entry.buf) then return end
    vim.api.nvim_buf_clear_namespace(entry.buf, ns, 0, -1)
    local line = vim.api.nvim_buf_get_lines(entry.buf, 0, 1, false)[1] or ''
    if entry.prompt and entry.prompt ~= '' then
      pcall(vim.api.nvim_buf_set_extmark, entry.buf, ns, 0, 0, {
        virt_text = { { entry.prompt, 'UiAccent' } },
        virt_text_pos = 'inline',
        right_gravity = false,
      })
    end
    if line == '' and entry.placeholder and entry.placeholder ~= '' then
      pcall(vim.api.nvim_buf_set_extmark, entry.buf, ns, 0, 0, {
        virt_text = { { entry.placeholder, 'UiMuted' } },
        virt_text_pos = 'overlay',
      })
    end
  end

  local function build_win_cfg(parent_win, row)
    local parent_cfg = vim.api.nvim_win_get_config(parent_win)
    local width = math.max(1, vim.api.nvim_win_get_width(parent_win))
    local zindex = (type(parent_cfg.zindex) == 'number' and parent_cfg.zindex or 50) + 1
    return {
      relative = 'win',
      win = parent_win,
      row = row,
      col = 0,
      width = width,
      height = 1,
      style = 'minimal',
      focusable = true,
      zindex = zindex,
    }
  end

  local function sync_input(handle, specs)
    if handle.unmounted or not specs or #specs == 0 then
      close_input(handle)
      return
    end

    local spec = specs[1]
    local parent_win = handle.win
    if not parent_win or not vim.api.nvim_win_is_valid(parent_win) then
      close_input(handle)
      return
    end

    local entry = handle._input
    if entry and (not entry.buf or not vim.api.nvim_buf_is_valid(entry.buf) or entry.parent_win ~= parent_win) then
      close_input(handle)
      entry = nil
    end

    if not entry then
      local buf = vim.api.nvim_create_buf(false, true)
      vim.bo[buf].buftype = 'nofile'
      vim.bo[buf].bufhidden = 'wipe'
      vim.bo[buf].swapfile = false
      vim.bo[buf].buflisted = false
      vim.bo[buf].modifiable = true
      local initial = tostring(spec.value or '')
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { initial })

      local win = vim.api.nvim_open_win(buf, false, build_win_cfg(parent_win, spec.row or 0))
      vim.wo[win].wrap = false
      vim.wo[win].cursorline = false

      local augroup = 'PactInput_' .. tostring(buf)
      entry = {
        buf = buf,
        win = win,
        parent_win = parent_win,
        augroup = augroup,
        row = spec.row or 0,
        last_text = initial,
        prompt = spec.prompt or '',
        placeholder = spec.placeholder or '',
        on_change = spec.on_change,
        on_submit = spec.on_submit,
        syncing = false,
      }
      handle._input = entry
      handle.input_buf = buf
      handle.input_win = win

      local grp = vim.api.nvim_create_augroup(augroup, { clear = true })
      vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
        group = grp,
        buffer = buf,
        callback = function()
          if entry.syncing or handle.unmounted or handle._input ~= entry then return end
          local cur = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ''
          paint_chrome(entry)
          if cur == entry.last_text then return end
          entry.last_text = cur
          if type(entry.on_change) == 'function' then entry.on_change('change', cur) end
        end,
      })

      local function submit()
        if handle.unmounted or handle._input ~= entry then return end
        local cur = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ''
        if type(entry.on_submit) == 'function' then entry.on_submit('submit', cur) end
      end

      vim.keymap.set({ 'n', 'i' }, '<CR>', submit, { buffer = buf, silent = true, nowait = true })
      paint_chrome(entry)
      return
    end

    entry.on_change = spec.on_change
    entry.on_submit = spec.on_submit
    entry.prompt = spec.prompt or ''
    entry.placeholder = spec.placeholder or ''

    if entry.win and vim.api.nvim_win_is_valid(entry.win) then
      local next_row = spec.row or 0
      if next_row ~= entry.row then
        entry.row = next_row
        pcall(vim.api.nvim_win_set_config, entry.win, build_win_cfg(parent_win, next_row))
      end
    end

    local desired = tostring(spec.value or '')
    if desired ~= entry.last_text then
      entry.syncing = true
      entry.last_text = desired
      pcall(vim.api.nvim_buf_set_lines, entry.buf, 0, -1, false, { desired })
      entry.syncing = false
    end

    paint_chrome(entry)
  end

  return { sync_input = sync_input }
end
