local lazy = require('core.lazy')

local surfaces = lazy('surfaces')
local vgit = lazy('agent_ui.vgit')
local fences = lazy('core.fences')
local Timer = require('core.Timer')
local async = lazy('agent_ui.async')
local console = lazy('core.console')
local list = lazy('core.utils.list')
local object = lazy('core.utils.object')
local notice = lazy('agent_ui.ui.notice')
local client = require('agent_ui.client')
local Window = require('core.editor.Window')
local register = lazy('core.editor.register')
local Renderer = lazy('ui.markdown.Renderer')
local theme = lazy('agent_ui.transcript.theme')
local edits = lazy('agent_ui.transcript.view.edits')
local help = require('agent_ui.transcript.view.help')
local actions = require('agent_ui.transcript.actions')
local links = require('agent_ui.transcript.view.links')
local Block = require('agent_ui.transcript.model.Block')
local motions = require('agent_ui.transcript.view.motions')
local PermissionsView = lazy('agent_ui.ui.PermissionsView')
local link_text = require('agent_ui.transcript.model.link_text')
local hit_test = require('agent_ui.transcript.model.content.hit_test')

local commands = {}

commands.FILE_CATEGORY = {
  [Block.CATEGORY.read] = true,
  [Block.CATEGORY.edit] = true,
  [Block.CATEGORY.delete] = true,
  [Block.CATEGORY.move] = true,
}

actions.bind('diff', function(view)
  return edits.show_edit(view)
end)

function commands.target_at(view, window)
  local cursor = window:get_cursor()
  local row, col = cursor[1] - 1, cursor[2]
  local document, dir = view.document, view.session.dir
  local here = document:block_at(row)
  local link = here and link_text.at(here.links, row - here.start + 1, col)

  if link then return links.resolve(Renderer.INLINE.link, link.target, dir) end

  local kind_result = document.renderer:inline_at(row, col)
  local kind, text = kind_result and kind_result.kind, kind_result and kind_result.text

  if kind then
    local target = links.resolve(kind, text, dir)

    if target then return target end
  end

  local block = document:block_at(row)

  if not block then return nil end

  if block.kind == Block.KIND.diff then
    local line = Block.file_line(block, row)
    local target = links.resolve(Renderer.INLINE.link, block.path, dir)

    if target then return { path = target.path, line = line } end
  end

  if block.kind == Block.KIND.tool then
    local location = block.locations and block.locations[1]

    if location then
      local target = links.resolve(Renderer.INLINE.link, location.path, dir)

      if target then return { path = target.path, line = location.line or target.line } end
    end

    if commands.FILE_CATEGORY[block.category] and block.argument then
      return links.resolve(Renderer.INLINE.link, block.argument, dir)
    end
  end
end

function commands.jump(view, direction)
  return motions.jump(view, motions.KIND.turn, direction)
end

function commands.toggle_at(view, window, fold_row, row)
  window:set_cursor({ fold_row, 0 })

  local opening = window:fold_closed(fold_row)

  window:normal(opening and 'zo' or 'zc')
  window:set_cursor({ row, 0 })

  if view.remember_fold then view:remember_fold(fold_row, opening) end

  if opening then view:reveal(fold_row) end

  return view
end

function commands.open_member(view, member)
  local session = member and client.session(member.key)

  if not session then
    notice.info('Agent: ' .. (member and member.key or 'that agent') .. ' has ended')
    return true
  end

  if view.display then view.display.open(session) end

  return true
end

function commands.send_queued(view, block)
  local ok, err = view.session:send_now(block.slot)

  if not ok then notice.info('Agent: ' .. tostring(err)) end

  return true
end

function commands.dismiss_queued(view)
  local row = Window.get_current():get_cursor()[1]
  local block = view.document:block_at(row - 1)
  if not block or block.kind ~= Block.KIND.queued then return end

  if not view.session.prompts:dismiss(block.slot, block.id) then notice.info('Agent: queue has changed') end
end

function commands.activate(view)
  local window = Window.get_current()
  local row = window:get_cursor()[1]
  local at = view.document:block_at(row - 1)

  if at and at.kind == Block.KIND.queued then return commands.send_queued(view, at) end

  if at and at.kind == Block.KIND.fleet then
    if row > at.start + 1 and not window:fold_closed(row) then
      return commands.open_member(view, at.members[row - at.start - 1])
    end

    view:touch_fleet(at.id)
  end

  if window:fold_closed(row) then
    window:normal('zo')
    if view.remember_fold then view:remember_fold(row, true) end
    view:reveal(row)

    return true
  end

  if at and at.kind == Block.KIND.tool and not at.parent and at.index then
    local first = view.document.blocks[at.index + 1]

    if first and first.parent == at.id and first.sibling == 1 and window:fold_level(first.start + 1) > 0 then
      commands.toggle_at(view, window, first.start + 1, row)

      return true
    end
  end

  local head = view.document:block_at(row - 1)
  local thought = head ~= nil and head.kind == Block.KIND.thought and #head.lines > 1 and head.first_event ~= nil

  if thought and not view.document.revealed[head.first_event] then
    view:toggle_reveal(head)

    return true
  end

  if links.open(commands.target_at(view, window), window) then return true end

  if thought then
    view:toggle_reveal(head)
    window:set_cursor({ head.start + 1, 0 })

    return true
  end

  if head and head.folds and head.folds[1] and row == head.start + 1 then
    commands.toggle_at(view, window, head.start + head.folds[1][1] + 1, row)
    return true
  end

  if window:fold_level(row) > 0 then
    window:normal('zc')
    if view.remember_closed then view:remember_closed(window, row) end

    return true
  end

  local block = view.document:block_at(row - 1)

  if block and block.grouped then
    commands.toggle_at(view, window, block.finish + 1, row)
    return true
  end

  if block and block.kind == Block.KIND.collapsed then
    view:expand()
    window:set_cursor({ 1, 0 })
    return true
  end

  if block and block.folds and block.folds[1] then
    commands.toggle_at(view, window, block.start + block.folds[1][1] + 1, row)
    return true
  end

  return false
end

function commands.open_target(view)
  local window = Window.get_current()

  return links.open(commands.target_at(view, window), window) or false
end

function commands.run_block_action(view, key)
  local window = Window.get_current()
  local block = view.document:block_at(window:get_cursor()[1] - 1)

  return actions.run(view, block, key)
end

function commands.path_at(view)
  local target = commands.target_at(view, Window.get_current())

  return target and target.path or nil
end

function commands.git_diff(view)
  local path = view:path_at()

  if not path then return false, 'no file here' end

  return vgit.git_diff(path)
end

function commands.fork_point(view, row)
  local blocks = view.document.blocks
  local block = view.document:block_at(row)

  if not block then return nil end

  local from = block.kind == Block.KIND.prompt and block.index - 1 or block.index

  for i = from, 1, -1 do
    local candidate = blocks[i]

    if candidate and candidate.kind == Block.KIND.message and not candidate.depth and candidate.message_id ~= nil then
      return candidate.message_id
    end
  end
end

function commands.fork(view)
  local session = view.session

  if not session:can('fork') then return false, 'this agent cannot fork sessions' end

  local at_message = session:can('fork_at_message')
  local message_id = at_message and view:fork_point(Window.get_current():get_cursor()[1] - 1)

  if not at_message then
    console.notify_now('Agent: this agent forks a whole session; forking from the latest message')
  elseif not message_id then
    console.notify_now('Agent: no reply before this point; forking from the latest message')
  end

  local operation = client.fork(session, message_id)
  async.detach(function()
    local forked, err = async.await(operation)
    Timer.schedule(function()
      if err then return console.notify_now('Agent: could not fork: ' .. tostring(err), 'warn') end

      if view.display then view.display.open(forked) end
    end)
  end)
  async.drain()

  return true
end

function commands.yank_token(view, block)
  local window = Window.get_current()
  local row = window:get_cursor()[1] - 1
  local col = window:get_cursor()[2]
  local hit = hit_test.at(block, row, col)

  if hit and hit.text then
    register.set(hit.text)

    return { text = hit.text, kind = hit.kind or 'token' }
  end
end

function commands.yank_block(view, block, name)
  if not block then return nil end

  local row = Window.get_current():get_cursor()[1] - 1

  if block.kind == Block.KIND.diff and block.edit then
    local patch = vgit.patch_text(block.edit)

    register.set(patch, name)

    return { text = patch, kind = 'patch' }
  end

  local lines = link_text.restore(block.lines, block.links)
  local span = fences.fenced_at(lines, row - block.start + 1)
  local first, last = span and span.first, span and span.last
  local text = list.slice(lines, first or 1, last or #lines)

  if not first and lines[1] and lines[1]:match('^>') then
    text = object.map(function(line)
      return (line:gsub('^> ?', ''))
    end, text)
  end

  register.set(text, name)

  return { text = text, kind = first and 'code block' or 'block' }
end

function commands.yank(view, name)
  local row = Window.get_current():get_cursor()[1] - 1
  local block = view.document:block_at(row)
  local action = view:run_block_action('yank')

  if action.handled then return action.result end

  return view:yank_block(block, name)
end

function commands.describe_choice(view, choice, current)
  local mark = choice.value == current and theme.CURRENT_ICON or '  '

  return mark .. (choice.name or choice.value) .. (choice.description and ('  ' .. choice.description) or '')
end

function commands.pick_model(view)
  local session = view.session
  local option = session:option('model')

  if not option or (option.kind and option.kind ~= 'select') then
    return console.notify_now('Agent: this agent offers no model option', 'info')
  end

  console.select(option.choices, {
    prompt = option.name or 'Model',
    format_item = function(choice)
      return commands.describe_choice(view, choice, option.current)
    end,
  }, function(choice)
    if choice then session:set_option(option.id, choice.value) end
  end)
end

function commands.fold_tools(view, close)
  local window = Window.get_current()
  local following = view.following:follows(window)
  local changed = 0

  for _, block in ipairs(view.document.blocks) do
    local fold = block.kind == Block.KIND.tool and block.folds and block.folds[1]

    if fold then
      local row = block.start + fold[1] + 1

      if window:fold_closed(row) ~= close then
        window:set_fold(row, close)
        changed = changed + 1
      end
    end
  end

  if following and changed > 0 then view:follow(window) end

  if changed > 0 then return true end
  return false, close and 'no open tool output' or 'no folded tool output'
end

function commands.show_help(view)
  return surfaces.panel({ title = 'Agent keys', markdown = help.markdown(view:bindings()) })
end

function commands.show_permissions(view)
  return surfaces.add(PermissionsView(view.session)):open()
end

return commands
