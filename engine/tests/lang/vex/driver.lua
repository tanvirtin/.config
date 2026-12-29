local root, mode = arg[1], arg[2]
if mode == 'off' then
  jit.off()
else
  jit.on()
end
assert(jit.status() == (mode == 'on'), 'requested JIT mode unavailable')
local cases = vim.json.decode(table.concat(vim.fn.readfile(root .. '/cases.json'), '\n'))
local special = { nan = 0 / 0, inf = math.huge, ['-inf'] = -math.huge }
local driver = {}

function driver.checkCart(cart, trace)
  local notes = 0
  local stop = cart.subscribe(function()
    notes = notes + 1
  end)
  for i, step in ipairs(trace) do
    local ok, err = pcall(cart[step.action])
    if step.action == 'fail' then
      assert(not ok and tostring(err):find('list index out of bounds', 1, true), 'expected bounds error')
    else
      assert(ok, err)
    end
    assert(#cart.items == step.count and cart.count == step.count, 'size at step ' .. i)
    for j, value in ipairs(cart.items) do
      assert(value == (j == 1 and 1 or 2), 'contents at step ' .. i)
    end
    local selection = cart.selection
    if selection == nil then selection = vim.NIL end
    assert(selection == step.selection, 'selection at step ' .. i)
    assert(notes == step.notifications, 'notifications at step ' .. i)
  end
  stop()
end

function driver.checkInstructions(fn, patterns)
  local bc = require('jit.util').funcbc
  local names = require('jit.vmdef').bcnames
  local seen = {}
  for pc = 1, math.huge do
    local ins = bc(fn, pc)
    if not ins then break end
    local offset = bit.band(ins, 255) * 6
    seen[vim.trim(names:sub(offset + 1, offset + 6))] = true
  end
  for pattern in patterns:gmatch('%S+') do
    local op = pattern:gsub('^!', '')
    assert((seen[op] == true) == (op == pattern), pattern .. ' failed: ' .. vim.inspect(seen))
  end
end

function driver.check(case)
  local module = dofile(root .. '/' .. case.artifact)
  if #case.trace > 0 then return driver.checkCart(module.Cart, case.trace) end
  local fn = assert(module[case.entry])
  if case.opcodes ~= '' then driver.checkInstructions(fn, case.opcodes) end
  local args = {}
  if case.index ~= vim.NIL then args[1] = special[case.index] or assert(tonumber(case.index)) end
  local result = vim.F.pack_len(pcall(fn, unpack(args)))
  if case.expected == 'bounds' then
    assert(not result[1] and tostring(result[2]):find('list index out of bounds', 1, true), vim.inspect(result))
    return
  end
  assert(result[1], result[2])
  assert(result.n == 2, 'expected one return value, got ' .. (result.n - 1))
  local expected = vim.json.decode(case.expected)
  if expected == vim.NIL then expected = nil end
  assert(vim.deep_equal(expected, result[2]), 'expected ' .. case.expected .. ', got ' .. vim.inspect(result[2]))
end

for id, case in ipairs(cases) do
  local ok, err = pcall(driver.check, case)
  if not ok then
    local category = tostring(err):match('(%w+) at step %d+')
    if category then io.stderr:write(('VEX-TRACE %d %s\n'):format(id, category)) end
    error('JIT ' .. mode .. ' ' .. vim.inspect(case) .. ': ' .. tostring(err))
  end
end
print(('Vex fixtures (JIT %s): %d passed'):format(mode, #cases))
