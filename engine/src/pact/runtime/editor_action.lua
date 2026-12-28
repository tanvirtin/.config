return function()
  local vim = _G.vim
  local function editor_action(action, args, host_ctl)
    if action == 'close' then
      if host_ctl and type(host_ctl.close) == 'function' then host_ctl.close() end
      return true
    end
    if action == 'jump' then
      local bufnr = tonumber(args[1])
      local line = tonumber(args[2]) or 1
      local col = tonumber(args[3]) or 1
      local src_win = host_ctl and host_ctl.source_win or nil
      if host_ctl and type(host_ctl.close) == 'function' then host_ctl.close() end
      if src_win and vim.api.nvim_win_is_valid(src_win) then vim.api.nvim_set_current_win(src_win) end
      if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
        if vim.api.nvim_get_current_buf() ~= bufnr then vim.api.nvim_win_set_buf(0, bufnr) end
      end
      local total = math.max(1, vim.api.nvim_buf_line_count(0))
      vim.api.nvim_win_set_cursor(0, { math.max(1, math.min(line, total)), math.max(0, col - 1) })
      return true
    end
    if action == 'open' then
      local path = tostring(args[1] or '')
      if host_ctl and type(host_ctl.close) == 'function' then host_ctl.close() end
      if path ~= '' then vim.cmd('edit ' .. vim.fn.fnameescape(path)) end
      return true
    end
    return false
  end

  return { editor_action = editor_action }
end
