return function()
  local vim = _G.vim
  local function read_editor(target, read_buffer, read_cursor, read_diagnostics)
    local win = target and target.win or nil
    if not win or not vim.api.nvim_win_is_valid(win) then
      local sl_win = vim.g.statusline_winid
      if sl_win and sl_win ~= 0 and vim.api.nvim_win_is_valid(sl_win) then
        win = sl_win
      else
        win = vim.api.nvim_get_current_win()
      end
    end
    local buf = target and target.buf or nil
    if not buf or not vim.api.nvim_buf_is_valid(buf) then buf = vim.api.nvim_win_get_buf(win) end
    local out = {}
    if read_buffer then out.buffer = read_buffer(buf) end
    if read_cursor then out.cursor = read_cursor(win) end
    if read_diagnostics then out.diagnostics = read_diagnostics(buf) end
    return out
  end

  return { read_editor = read_editor }
end
