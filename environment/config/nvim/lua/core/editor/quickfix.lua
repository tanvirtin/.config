local quickfix = {}

function quickfix.set(items, opts)
  opts = opts or {}

  local entries = {}

  for _, item in ipairs(items) do
    entries[#entries + 1] = {
      filename = item.path,
      lnum = item.line or 1,
      col = item.col or 1,
      text = item.text or '',
    }
  end

  vim.fn.setqflist({}, ' ', { title = opts.title, items = entries })

  if opts.open then vim.cmd('copen') end

  return #entries
end

function quickfix.get_entry(win, row)
  local info = vim.fn.getwininfo(win)[1]
  if not info then return end
  local opts = { idx = row, items = 1 }
  local list = info.loclist == 1 and vim.fn.getloclist(win, opts) or vim.fn.getqflist(opts)
  local entry = list.items[1]
  if not entry then return end

  return {
    path = entry.bufnr > 0 and vim.api.nvim_buf_get_name(entry.bufnr) or '',
    line = entry.lnum,
    col = entry.col,
    text = entry.text,
  }
end

function quickfix.get()
  local list = vim.fn.getqflist({ title = 1, items = 1 })
  local items = {}

  for _, entry in ipairs(list.items or {}) do
    items[#items + 1] = {
      path = entry.bufnr > 0 and vim.api.nvim_buf_get_name(entry.bufnr) or '',
      line = entry.lnum,
      col = entry.col,
      text = entry.text,
    }
  end

  return { title = list.title, items = items }
end

return quickfix
