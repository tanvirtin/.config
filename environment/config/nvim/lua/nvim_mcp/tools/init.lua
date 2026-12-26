local console = require('core.console')
local schema = require('core.schema')
local policy = require('acp.policy')
local util = require('nvim_mcp.tools.util')
local object = require('core.utils.object')
local list = require('core.utils.list')
local json = require('core.utils.json')

local tools = {}

tools.BUILTIN = { 'editor', 'buffer', 'lsp', 'ui', 'layout', 'exec', 'git' }

tools.set_focus = util.set_focus
tools.locations = util.locations

local RISKS = {
  [policy.RISK.read] = true,
  [policy.RISK.write] = true,
  [policy.RISK.exec] = true,
  [policy.RISK.destructive] = true,
}

local sets, order, by_name

local observers = {}
local notes = {}

tools.RETRY = '_retry_ms'

function tools.observe_edits(name, fn)
  observers[name] = fn
end

function tools.attach_notes(name, fn)
  notes[name] = fn
end

local function with_notes(value, caller)
  if type(value) == 'table' and value[tools.RETRY] then return value end

  local attached = {}

  for name, fn in pairs(notes) do
    local ok, found = pcall(fn, caller)

    if not ok then
      console.warn(string.format('a note source (%s) failed: %s', name, tostring(found)))
    else
      list.extend(attached, found or {})
    end
  end

  if #attached == 0 then return value end

  if value == nil then value = json.null end

  local text = type(value) == 'string' and value or json.encode(value)

  return text .. '\n\n' .. table.concat(attached, '\n\n')
end

local function edited(caller)
  return function(diff)
    for name, fn in pairs(observers) do
      local ok, err = pcall(fn, caller, diff)

      if not ok then console.warn(string.format('an edit observer (%s) failed: %s', name, tostring(err))) end
    end
  end
end

local function check(set, entry)
  local where = string.format('toolset %s, tool %s', set, tostring(entry.name))

  assert(type(entry.name) == 'string' and entry.name ~= '', where .. ': name must be a string')
  assert(RISKS[entry.risk], where .. ': risk must be read, write, exec or destructive')
  assert(type(entry.summary) == 'string', where .. ': summary must be a string')
  assert(type(entry.params) == 'table', where .. ': params must be a list of fields')
  assert(type(entry.fn) == 'function', where .. ': fn must be a function')
end

function tools._register_set(set, entries)
  local names = {}
  local stored = {}

  for _, entry in ipairs(entries) do
    check(set, entry)

    for other, other_entries in pairs(sets) do
      for _, existing in ipairs(other ~= set and other_entries or {}) do
        assert(existing.name ~= entry.name, string.format('tool %s is already in toolset %s', entry.name, other))
      end
    end

    assert(not names[entry.name], string.format('toolset %s lists %s twice', set, entry.name))
    names[entry.name] = true
    stored[#stored + 1] = object.extend({}, entry, { kind = 'editor' })
  end

  if not sets[set] then order[#order + 1] = set end

  sets[set] = stored
  by_name = nil
end

local function load()
  if sets then return end

  sets, order = {}, {}

  for _, name in ipairs(tools.BUILTIN) do
    tools._register_set(name, require('nvim_mcp.tools.' .. name))
  end
end

function tools.register(set, entries)
  load()
  tools._register_set(set, entries)
end

function tools.unregister(set)
  load()

  if not sets[set] then return end

  sets[set] = nil
  order = object.filter(function(name)
    return name ~= set
  end, order)
  by_name = nil
end

function tools.entries()
  load()

  local out = {}

  for _, set in ipairs(order) do
    list.extend(out, sets[set])
  end

  return out
end

function tools.definitions()
  return object.map(function(entry)
    return {
      name = entry.name,
      kind = entry.kind,
      risk = entry.risk,
      always_ask = entry.risk == policy.RISK.destructive or entry.always_ask == true or nil,
      destructive_hint = entry.destructive_hint,
      max_result_chars = entry.max_result_chars,
      always_load = entry.always_load,
      handoffs = entry.handoffs,
      summary = entry.summary,
      params = entry.params,
    }
  end, tools.entries())
end

local function index()
  if not by_name then
    local entries = tools.entries()

    by_name = {}

    for _, entry in ipairs(entries) do
      by_name[entry.name] = entry
    end
  end

  return by_name
end

function tools.always_ask(name)
  local entry = index()[name]

  return entry ~= nil and (entry.risk == policy.RISK.destructive or entry.always_ask == true)
end

function tools.risk(name)
  local entry = index()[name]

  return entry and entry.risk
end

function tools.run(name, args, caller, waited, cwd)
  local entry = index()[name]

  if not entry then util.fail('unknown editor tool: ' .. tostring(name)) end

  local coerced, errors = schema.validate(schema.model(entry.params), args or {})

  if errors then util.fail('invalid arguments for ' .. name .. ': ' .. schema.format_errors(errors)) end

  caller = caller ~= '' and caller or nil

  return util.with_cwd(cwd, function()
    return with_notes(
      entry.fn(coerced, { caller = caller, cwd = util.get_cwd(), edited = edited(caller), waited = waited or 0 }),
      caller
    )
  end)
end

return tools
