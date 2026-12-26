local keymap = {}

local function resolve_opts(opts)
  opts = opts or {}

  local key = opts.key
  local mode = opts.mode
  local desc = opts.desc
  local mapping = opts.mapping
  local silent = opts.silent == nil and true or opts.silent
  local noremap = opts.noremap == nil and true or opts.noremap

  if mapping then
    if type(mapping) == 'table' then
      key = mapping.key
      desc = mapping.desc
    else
      key = mapping
    end
  end

  return { key = key, mode = mode, desc = desc, silent = silent, noremap = noremap }
end

function keymap.set(opts, callback)
  local key_result = resolve_opts(opts)
  local key, mode, desc, silent, noremap =
    key_result.key, key_result.mode, key_result.desc, key_result.silent, key_result.noremap

  vim.keymap.set(mode, key, callback, {
    desc = desc,
    silent = silent,
    noremap = noremap,
  })

  return keymap
end

function keymap.buffer_set(buffer, opts, callback)
  local key_result = resolve_opts(opts)
  local key, mode, desc, silent, noremap =
    key_result.key, key_result.mode, key_result.desc, key_result.silent, key_result.noremap

  vim.keymap.set(mode, key, callback, {
    desc = desc,
    silent = silent,
    noremap = noremap,
    nowait = true,
    buffer = buffer.bufnr,
    expr = opts.expr,
  })

  return keymap
end

function keymap.buffer_del(buffer, opts)
  local key_result = resolve_opts(opts)
  local key, mode = key_result.key, key_result.mode

  pcall(vim.keymap.del, mode, key, { buffer = buffer.bufnr })

  return keymap
end

function keymap.sync_buffer(buffer, mode, keys, callback, desc, enabled)
  local existing = {}
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(buffer.bufnr, mode)) do
    existing[mapping.lhsraw] = mapping
  end

  for _, key in ipairs(keys) do
    local mapping = existing[vim.keycode(key)]
    if enabled and not mapping then
      vim.keymap.set(mode, key, callback, { buffer = buffer.bufnr, silent = true, desc = desc })
    elseif not enabled and mapping and mapping.callback == callback then
      vim.keymap.del(mode, key, { buffer = buffer.bufnr })
    end
  end
end

function keymap.define(keymaps)
  for commands, callback in pairs(keymaps) do
    if type(callback) == 'table' then
      local config = callback
      keymap.set(config, config.handler)
    else
      commands = vim.split(commands, ' ')
      local config = {
        mode = commands[1],
        key = commands[2],
      }
      keymap.set(config, callback)
    end
  end

  return keymap
end

function keymap.count()
  return vim.v.count1
end

function keymap.get_count()
  return vim.v.count
end

function keymap.feed(keys, mode)
  vim.api.nvim_feedkeys(vim.keycode(keys), mode or 'n', false)
end

function keymap.type_text(text)
  vim.api.nvim_feedkeys(text, 'n', false)
end

function keymap.lhs_of(command, mode)
  local leader = vim.g.mapleader or '\\'

  for _, binding in ipairs(vim.api.nvim_get_keymap(mode or 'n')) do
    if binding.rhs and binding.rhs:find(command, 1, true) then
      local lhs = binding.lhs

      if lhs:sub(1, #leader) == leader then lhs = '<leader>' .. lhs:sub(#leader + 1) end

      return lhs
    end
  end
end

return keymap
