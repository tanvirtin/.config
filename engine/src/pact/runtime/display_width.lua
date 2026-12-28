return function()
  local function display_width(text)
    if _G.vim and _G.vim.fn and _G.vim.fn.strdisplaywidth then return _G.vim.fn.strdisplaywidth(text) end
    return #text
  end

  return { display_width = display_width }
end
