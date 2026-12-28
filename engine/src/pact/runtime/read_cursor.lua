return function()
  local vim = _G.vim
  local function read_cursor(win)
    local ok, pos = pcall(vim.api.nvim_win_get_cursor, win)
    return {
      line = ok and pos[1] or 1,
      col = ok and (pos[2] + 1) or 1,
    }
  end

  return { read_cursor = read_cursor }
end
