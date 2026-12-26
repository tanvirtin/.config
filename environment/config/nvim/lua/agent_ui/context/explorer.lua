local fs = require('core.system.fs')
local json = require('core.utils.json')

local explorer = {}

function explorer._read_snacks(win)
  local snacks = package.loaded.snacks
  if not snacks then return end

  for _, picker in ipairs(snacks.picker.get({ source = 'explorer' })) do
    if picker.list.win.win == win or picker.input.win.win == win then
      local item = picker:current()
      if item then
        return { source = 'Snacks Explorer', path = item.file, kind = item.dir and 'directory' or 'file' }
      end
    end
  end
end

function explorer._read_neo_tree(win)
  local manager = package.loaded['neo-tree.sources.manager']
  local state = manager and manager.get_state_for_window(win)
  local node = state and state.tree and state.tree:get_node()

  if node and (node.type == 'file' or node.type == 'directory') then
    return { source = 'Neo-tree', path = node.path, kind = node.type }
  end
end

local readers = {
  ['neo-tree'] = explorer._read_neo_tree,
  snacks_picker_list = explorer._read_snacks,
  snacks_picker_input = explorer._read_snacks,
}

function explorer.capture(window)
  local win = window.win_id
  local read = readers[window:get_buffer():get_option('filetype')]
  if not read then return end

  local ok, selected = pcall(read, win)
  if not ok or not selected then return end
  local name, path, kind = selected.source, selected.path, selected.kind
  if type(path) ~= 'string' or path == '' then return end

  local quoted = json.encode(path):gsub('<', '\\u003c'):gsub('>', '\\u003e')
  return {
    {
      label = '@' .. fs.basename(path) .. (kind == 'directory' and '/' or ''),
      text = string.format('The user selected the %s %s in %s.', kind, quoted, name),
    },
  }
end

return explorer
