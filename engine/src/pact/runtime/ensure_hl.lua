return function()
  local vim = _G.vim
  local cache = {}

  local function ensure_hl(fill, bold)
    if type(fill) ~= 'string' or fill == '' then return nil end
    if fill:sub(1, 1) ~= '#' then return fill end
    local key = fill .. (bold and '_b' or '')
    local group = cache[key]
    if group then return group end
    group = 'PactDirect_' .. fill:gsub('[^%w]', '') .. (bold and '_B' or '')
    vim.api.nvim_set_hl(0, group, { fg = fill, bold = bold == true })
    cache[key] = group
    return group
  end

  return { ensure_hl = ensure_hl }
end
