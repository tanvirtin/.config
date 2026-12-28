return function()
  local vim = _G.vim
  local function read_buffer(buf)
    local path = vim.api.nvim_buf_get_name(buf)
    local name = path ~= '' and vim.fn.fnamemodify(path, ':t') or '[No Name]'
    return {
      bufnr = buf,
      name = name,
      path = path,
      modified = vim.bo[buf].modified == true,
      filetype = vim.bo[buf].filetype or '',
    }
  end

  return { read_buffer = read_buffer }
end
