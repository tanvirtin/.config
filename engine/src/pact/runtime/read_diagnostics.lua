return function()
  local vim = _G.vim
  local _DIAG_SEV = { 'error', 'warn', 'info', 'hint' }

  local function read_diagnostics(buf)
    local raw = vim.diagnostic.get(buf) or {}
    local items = {}
    for idx, d in ipairs(raw) do
      local lnum = (d.lnum or 0) + 1
      local col = (d.col or 0) + 1
      items[#items + 1] = {
        id = tostring(idx) .. ':' .. tostring(lnum) .. ':' .. tostring(col),
        bufnr = d.bufnr or buf,
        line = lnum,
        col = col,
        severity = _DIAG_SEV[d.severity] or 'info',
        message = tostring(d.message or ''):gsub('[\r\n]+', ' '),
      }
    end
    return items
  end

  return { read_diagnostics = read_diagnostics }
end
