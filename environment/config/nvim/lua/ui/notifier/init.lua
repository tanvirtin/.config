local lazy = require('core.lazy')

local Timer = require('core.Timer')
local console = require('core.console')
local motion = require('ui.design.motion')
local object = require('core.utils.object')
local Notification = require('ui.notifier.Notification')
local Stack = lazy('ui.notifier.Stack')

local notifier = {}

notifier.DEFAULTS = {
  timeout_ms = 4000,
  width = 52,
  max_visible = 4,
  in_ms = motion.DURATION.fast,
  out_ms = motion.DURATION.moderate,
  reduced = function()
    return false
  end,
}

notifier.config = object.extend({}, notifier.DEFAULTS)

local stack, original, last, next_id = nil, nil, nil, 0
local by_key = {}

local function current_stack()
  stack = stack or Stack(notifier.config)

  return stack
end

local function echo(item)
  local head = item.title and (item.title .. ': ') or ''

  console.echo({ { head .. item.message, item:style().echo } })
end

local function visible(item)
  return item ~= nil and stack ~= nil and stack:has(item.id)
end

function notifier.configure(opts)
  for key, value in pairs(opts or {}) do
    notifier.config[key] = value
  end

  return notifier
end

function notifier.notify(message, level, opts)
  if Timer.fast() then
    Timer.schedule(function()
      notifier.notify(message, level, opts)
    end)

    return
  end

  opts = type(opts) == 'table' and opts or {}
  level = Notification.level_of(level)

  if not level then return end

  local key = opts.id ~= nil and tostring(opts.id) or nil
  local fields = {
    message = Notification.text_of(message),
    level = level,
    title = type(opts.title) == 'string' and opts.title ~= '' and opts.title or nil,
    icon = type(opts.icon) == 'string' and opts.icon ~= '' and opts.icon or nil,
    key = key,
    count = 1,
    at = Timer.now(),
    timeout = notifier.config.timeout_ms,
  }
  local replaced = key and by_key[key]

  if visible(replaced) then
    fields.id = replaced.id
  elseif not key and visible(last) and Notification.same(fields, last) then
    fields.id, fields.count = last.id, last.count + 1
  else
    next_id = next_id + 1
    fields.id = next_id
  end

  local item = Notification(fields)

  local ok = pcall(function()
    current_stack():show(item)
  end)

  if ok then
    last = item
    if key then
      for existing_key, existing in pairs(by_key) do
        if not visible(existing) then by_key[existing_key] = nil end
      end
      by_key[key] = item
    end
  else
    echo(item)
  end

  return item.id
end

function notifier.dismiss(id)
  if stack then stack:dismiss(id) end
  for existing_key, existing in pairs(by_key) do
    if existing.id == id or not visible(existing) then by_key[existing_key] = nil end
  end
end

function notifier.dismiss_all()
  if stack then stack:dismiss_all() end
  by_key = {}
end

function notifier.visible()
  return stack and stack:visible() or {}
end

function notifier.setup(opts)
  notifier.configure(opts)

  if original then return notifier end

  original = console.get_notify()
  console.set_notify(notifier.notify)

  return notifier
end

function notifier.uninstall()
  if original then console.set_notify(original) end

  original = nil

  return notifier
end

function notifier.reset()
  if stack then pcall(stack.dismiss_all, stack) end

  stack, last, next_id, by_key = nil, nil, 0, {}

  return notifier
end

return notifier
