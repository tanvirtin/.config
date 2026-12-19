local object = require('core.utils.object')

local list = {}

list.is_list = vim.islist
list.extend = vim.list_extend
list.slice = vim.list_slice

list.is_empty = vim.tbl_isempty

function list.join(l, with)
  local result = ''

  for i = 1, #l do
    result = result .. l[i]
    if i ~= #l then result = result .. with end
  end

  return result
end

function list.pick(l, item)
  for i = 1, #l do
    if l[i] == item then return item end
  end

  return l[1]
end

function list.concat(a, ...)
  local lists = { ... }

  for i = 1, #lists do
    local b = lists[i]
    for j = 1, #b do
      a[#a + 1] = b[j]
    end
  end

  return a
end

function list.merge(t, ...)
  return list.concat(object.deep_copy(t), ...)
end

---@generic T, U
---@param l T[]
---@param callback fun(item: T, index: integer): U
---@return U[]
function list.map(l, callback)
  local new_list = {}

  for i = 1, #l do
    new_list[#new_list + 1] = callback(l[i], i)
  end

  return new_list
end

---@generic T
---@param l T[]
---@param callback fun(item: T, index: integer): boolean
---@return T[]
function list.filter(l, callback)
  local new_list = {}

  for i = 1, #l do
    local list_item = l[i]
    local result = callback(list_item, i)

    if result then new_list[#new_list + 1] = list_item end
  end

  return new_list
end

function list.each(l, callback)
  for i = 1, #l do
    local break_loop = callback(l[i], i)
    if break_loop then return end
  end
end

function list.reduce(l, accumulator, callback)
  for i = 1, #l do
    accumulator = callback(accumulator, l[i], i)
  end

  return accumulator
end

function list.find(l, callback)
  for i = 1, #l do
    local item = l[i]
    local found = callback(item, i)

    if found then return item end
  end
end

function list.replace(l, startIndex, endIndex, replacementItems)
  for i = endIndex, startIndex, -1 do
    table.remove(l, i)
  end
  for i, item in ipairs(replacementItems) do
    table.insert(l, startIndex + i - 1, item)
  end
  return l
end

return list
