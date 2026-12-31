local lazy = require('core.lazy')

local clock = require('ui.clock')
local vgit = lazy('agent_ui.vgit')
local Timer = require('core.Timer')
local event = require('core.event')
local asks = require('agent_ui.asks')
local Object = require('core.Object')
local client = lazy('agent_ui.client')
local console = require('core.console')
local context = lazy('agent_ui.context')
local notice = lazy('agent_ui.ui.notice')
local core_list = lazy('core.utils.list')
local animation = require('ui.animation')
local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local keymap = require('core.editor.keymap')
local settings = require('agent_ui.settings')
local events = require('agent_ui.types.events')
local EVENT, NOTICE = events.KIND, events.NOTICE
local theme = require('agent_ui.transcript.theme')
local motion = lazy('agent_ui.transcript.effects')
local hints = lazy('agent_ui.transcript.view.hints')
local session_types = lazy('agent_ui.types.session')
local links = require('agent_ui.transcript.view.links')
local Block = require('agent_ui.transcript.model.Block')
local fleet = require('agent_ui.transcript.model.fleet')
local winbar = require('agent_ui.transcript.view.winbar')
local commands = lazy('agent_ui.transcript.view.commands')
local bindings = lazy('agent_ui.transcript.view.bindings')
local WaitingNotice = require('agent_ui.asks.WaitingNotice')
local Document = require('agent_ui.transcript.view.Document')
local FoldText = require('agent_ui.transcript.view.FoldText')
local plans = require('agent_ui.transcript.view.plan_window')
local Following = require('agent_ui.transcript.view.Following')
local FleetMember = require('agent_ui.transcript.model.FleetMember')
local BlockBuilder = require('agent_ui.transcript.model.BlockBuilder')
local Layout = require('agent_ui.transcript.model.calculators.Layout')
local sticky_bottom = require('agent_ui.transcript.view.sticky_bottom')

local TranscriptView = Object:extend()

TranscriptView.FILETYPE = 'agent_ui'

TranscriptView.WINDOW_OPTIONS = {
  wrap = true,
  smoothscroll = true,
  linebreak = true,
  breakindent = true,
  breakindentopt = 'list:-1',
  number = false,
  relativenumber = false,
  list = false,
  conceallevel = 2,
  concealcursor = 'nvic',
  foldmethod = 'expr',
  foldexpr = FoldText.get_level,
  foldtext = FoldText.get_text,
  foldlevel = 0,
  foldenable = true,
  fillchars = 'fold: ,eob: ',
}

TranscriptView.LIST_PATTERN = [[^>\s\+\|^\s*[-*+]\s\+\|^\s*\d\+[.)]\s\+]]

TranscriptView.FOLD_OPTIONS = { 'foldexpr', 'foldtext', 'foldlevel', 'foldenable', 'foldmethod' }

function TranscriptView.buffer_name(session)
  return string.format('agent://%s %s', session.key, session_types.label(session))
end

function TranscriptView.turn_started(session)
  local prompts = session.log and session.log:get_prompts() or client.turns(session.history or {}).prompts
  local last = prompts[#prompts]

  return last and session.times and session.times[last] or nil
end

function TranscriptView:constructor(session, opts)
  opts = opts or {}

  local buffer = Buffer():create(true, true)

  buffer:set_option('bufhidden', 'hide')
  buffer:set_option('modifiable', false)
  buffer:set_option('filetype', TranscriptView.FILETYPE)
  buffer:set_option('formatlistpat', TranscriptView.LIST_PATTERN)
  pcall(buffer.set_name, buffer, TranscriptView.buffer_name(session))

  local document = Document(buffer.bufnr):attach()
  local view
  local animator = animation.timeline({
    on_error = function(err)
      console.notify_now('Agent: the transcript stopped animating: ' .. tostring(err), 'warn')
    end,
    visible = function()
      return view:is_shown()
    end,
  })

  view = {
    session = session,
    buffer = buffer,
    bufnr = buffer.bufnr,
    document = document,
    composer = opts.composer,
    display = opts.display,
    source = opts.source or {},
    beat_key = 'agent_ui.transcript.' .. buffer.bufnr,
    live = false,
    pacer = Timer(),
    animator = animator,
    plan = plans.create(animator),
    notice = WaitingNotice(session, buffer.bufnr, opts.display and opts.display.buffer_of),
    frame = 1,
    cache = {},
    fleet_folds = {},
    subagent_folds = {},
    _fleet_keys = {},
    layout = nil,
    edits = session.edits,
    dirty = true,
    landing = nil,
    following = nil,
    scheduled = false,
    disposed = false,
  }

  motion.attach(view)

  view.following = Following(function(window)
    return view:reserve(window)
  end)

  return view
end

function TranscriptView:windows()
  if not self.buffer:is_valid() then return {} end

  return self.buffer:get_windows()
end

function TranscriptView:is_visible()
  return #self:windows() > 0
end

function TranscriptView:is_shown()
  for _, window in ipairs(self:windows()) do
    if window:is_shown() then return true end
  end

  return false
end

function TranscriptView:sticky(window)
  local top = window:get_visible_range().top

  return Layout.prompt_above(self.document.blocks, top)
end

function TranscriptView:plan_window()
  local current = Window.get_current()

  if current:get_buffer().bufnr == self.bufnr then return current end

  for _, window in ipairs(Window.list_tab()) do
    if window:get_buffer().bufnr == self.bufnr then return window end
  end
end

function TranscriptView:_is_hydrating()
  return self.session.state == 'loading' and (#self.document.blocks == 0 or self._previewed == true)
end

function TranscriptView:_sync_plan_open()
  local open = plans.is_shown(self.plan)

  if self.document.state.plan_open ~= open then
    self.document.state.plan_open = open
    self.document:redecorate_kind(Block.KIND.plan)
  end
end

function TranscriptView:update_plan()
  plans.update(self.plan, self.session.log or self.session.history, self:plan_window())
  self:_sync_plan_open()
end

function TranscriptView:toggle_plan()
  plans.toggle(self.plan, self.session.log or self.session.history, self:plan_window())
  self:_sync_plan_open()
end

function TranscriptView:set_winbar(window)
  local target = self.display and self.display.is_target(self, window)
  local text = winbar.transcript(self.session, self:sticky(window), window:get_width(), target)

  if window:get_option('winbar') ~= text then window:set_option('winbar', text) end
end

function TranscriptView:style(window)
  self:set_winbar(window)

  for option, value in pairs(TranscriptView.WINDOW_OPTIONS) do
    if not option:find('^fold') then window:set_option(option, value) end
  end

  for _, option in ipairs(TranscriptView.FOLD_OPTIONS) do
    local value = TranscriptView.WINDOW_OPTIONS[option]

    if window:get_option(option) ~= value then window:set_option(option, value) end
  end
end

function TranscriptView.active_subagents(session)
  local active = {}
  local states = client.active_subagent_states()

  for _, child in pairs(session.children or {}) do
    if child.tool and states[child.state] then active[child.tool] = true end
  end

  for tool in pairs(session.background and session.background:tools() or {}) do
    active[tool] = true
  end

  return active
end

function TranscriptView.fleet_of(session, blocks)
  local snapshot = {}

  for _, child in ipairs(client.sessions(session.dir)) do
    if child.parent == session.key and child ~= session then snapshot[child.key] = FleetMember.of(child) end
  end

  for _, block in ipairs(blocks or {}) do
    if block.kind == Block.KIND.fleet then
      for _, member in ipairs(block.members or {}) do
        if not snapshot[member.key] then
          local child = client.session(member.key)

          if child then
            snapshot[member.key] = FleetMember.of(child)
          elseif (client.starting(member.key) or {}).state == true then
            snapshot[member.key] = FleetMember.starting(member.key)
          end
        end
      end
    end
  end

  return snapshot
end

function TranscriptView.fleet_active(blocks, snapshot, active)
  for _, block in ipairs(blocks or {}) do
    if block.kind == Block.KIND.fleet then
      for _, member in ipairs(block.members or {}) do
        if FleetMember.live(snapshot[member.key]) then
          active[block.id] = true
          break
        end
      end
    end
  end

  return active
end

function TranscriptView:active_now()
  local blocks = self.document.blocks
  local snapshot = TranscriptView.fleet_of(self.session, blocks)

  return {
    active = TranscriptView.fleet_active(blocks, snapshot, TranscriptView.active_subagents(self.session)),
    snapshot = snapshot,
  }
end

function TranscriptView.recently_failed(blocks, now)
  local window = theme.beat()

  for index = #blocks, math.max(#blocks - 12, 1), -1 do
    local block = blocks[index]

    if
      block.finished
      and now - block.finished <= window
      and (block.status == Block.STATUS.failed or (block.kind == Block.KIND.stop and block.reason ~= 'end_turn'))
    then
      return true
    end
  end

  return false
end

function TranscriptView:state(active, snapshot)
  local session = self.session

  if active == nil then
    local activity = self:active_now()
    active, snapshot = activity.active, activity.snapshot
  end

  return {
    key = session.key,
    fleet = snapshot,
    running = session:running(),
    loading = session:loading(),
    frame = self.frame,
    started = TranscriptView.turn_started(session),
    queue = session:queued(),
    waiting = session:waiting(),
    asks = asks.asks_of(session),
    width = self.document:text_width(),
    held = session:idle() and #session.queue > 0,
    active = active,
    owner = self.document,
    failed = TranscriptView.recently_failed(self.document.blocks, Timer.now()),
  }
end

function TranscriptView:land(window)
  motion.cancel_scroll(self)
  self.following:land(window, function()
    self.document:decorate_visible()
  end)
end

function TranscriptView:adopt(windows)
  for _, window in ipairs(windows) do
    if not self.following:settled(window) then self:land(window) end
  end
end

function TranscriptView:sync(windows)
  if self.session:loading() then return end

  windows = windows or self:windows()

  self:adopt(windows)

  for _, window in ipairs(windows) do
    if not self.following:resized(window) then self.following:observe(window) end
    self.following:sync(window)
  end

  if self.document:decorate_visible() then self.following:sync_all(windows) end
end

function TranscriptView:hold_end()
  self:sync()
end

function TranscriptView:watch(windows)
  windows = windows or self:windows()

  for _, window in ipairs(windows) do
    self:set_winbar(window)
  end

  self:sync(windows)
end

function TranscriptView:touch_fleet(id)
  self.fleet_folds[id] = 'user'
end

function TranscriptView:fold_fleets(state)
  local folds = self.fleet_folds
  local windows

  for _, block in ipairs(self.document.blocks) do
    local fold = block.kind == Block.KIND.fleet and block.folds and block.folds[1]

    if fold and folds[block.id] ~= 'user' then
      local wanted = state.active and state.active[block.id] and 'open' or 'closed'
      local seen = folds[block.id]

      folds[block.id] = wanted

      if seen ~= wanted and (seen ~= nil or wanted == 'open') then
        windows = windows or self:windows()

        for _, window in ipairs(windows) do
          window:set_fold(block.start + fold[1] + 1, wanted == 'closed')
        end
      end
    end
  end
end

function TranscriptView:cluster_at(row)
  local block = self.document:block_at(row)

  if not block or not block.parent or not block.depth or not block.sibling or not block.index then return nil end

  local first = self.document.blocks[block.index - block.sibling + 1]

  if not first or first.parent ~= block.parent then return nil end

  return { parent = first.parent, block = first }
end

function TranscriptView:remember_fold(row, open)
  local cluster = self:cluster_at(row - 1)
  local parent, first = cluster and cluster.parent, cluster and cluster.block

  if first and row == first.start + 1 then self.subagent_folds[parent] = open and 'open' or 'closed' end
end

function TranscriptView:remember_closed(window, row)
  local cluster = self:cluster_at(row - 1)
  local parent, first = cluster and cluster.parent, cluster and cluster.block

  if first and window:fold_closed(first.start + 1) then self.subagent_folds[parent] = 'closed' end
end

function TranscriptView:fold_subagents()
  if not next(self.subagent_folds) then return end

  local windows

  for _, block in ipairs(self.document.blocks) do
    local wanted = block.depth and block.sibling == 1 and self.subagent_folds[block.parent]

    if wanted then
      local closed = wanted == 'closed'

      windows = windows or self:windows()

      for _, window in ipairs(windows) do
        if window:fold_closed(block.start + 1) ~= closed then window:set_fold(block.start + 1, closed) end
      end
    end
  end
end

function TranscriptView:diff_layout()
  local layout = vgit.layout(settings.transcript:get('diff_layout'))

  if layout ~= 'split' then return layout end

  return layout .. ':' .. tostring(self.document:text_width())
end

function TranscriptView:write(history, state, stream)
  local session = self.session
  local layout = self:diff_layout()

  if layout ~= self.layout then
    self.cache = {}
    self.layout = layout
    stream = nil
  end

  local list = BlockBuilder.build(history, session.title, {
    log = session.log,
    times = session.times,
    dir = session.dir,
    running = state.running,
    loading = state.loading,
    waiting = state.waiting,
    cache = self.cache,
    index = session.log and session.log.turns,
    edits = self.edits,
    groups = true,
    is_steer_waiting = function(event)
      return session.is_steer_waiting ~= nil and session:is_steer_waiting(event)
    end,
    live_turns = not self.expanded and settings.transcript:get('live_turns') or nil,
    width = state.width,
    previous = stream
        and stream == history[#history]
        and state.width == self.document.width
        and #(state.queue or {}) == 0
        and self.document.blocks
      or nil,
  })

  local fleet_keys = {}

  for i, block in ipairs(list) do
    if block.kind == Block.KIND.fleet then
      for _, member in ipairs(block.members or {}) do
        fleet_keys[member.key] = true
      end

      list[i] = Block.clone(block, { digest = fleet.digest(block, state.fleet) })
    end
  end

  self._fleet_keys = fleet_keys

  core_list.extend(list, BlockBuilder.queued(state.queue, self.session.queue))

  self.document:write(list, state, { defer_draw = true })
  self.stream_event = history[#history]
  self:fold_fleets(state)
  self:fold_subagents()
end

function TranscriptView:pause()
  clock.remove(self.beat_key)
end

function TranscriptView:_render_frame()
  if self.disposed then return end
  local stream = self.scheduled and self.stream_event
  if self.scheduled then self.pacer:stop() end
  self.scheduled = false
  self.pending_frame = nil
  self.dirty = false
  self.rendered = Timer.now()

  if not self.buffer:is_valid() then return end

  local session = self.session
  local windows = self:windows()
  local loading = session:loading()

  self:adopt(windows)

  if not loading then
    for _, window in ipairs(windows) do
      if not self.following:resized(window) then self.following:observe(window) end
    end
  end

  local state = self:state()

  motion.before(self, state)

  local hydrating = self:_is_hydrating()
  if not loading then self._previewed = nil end
  local replay = loading and not hydrating
  if not replay or #self.document.blocks == 0 then
    if hydrating then self._previewed = true end
    self:write(replay and {} or session.history, state, stream)
  else
    self.document:tick(state)
  end

  for _, window in ipairs(windows) do
    self:set_winbar(window)
  end

  local landing = self.landing

  local preview = hydrating and #session.history > 0
  if preview or (landing ~= nil and not loading) then
    if preview then
      landing = true
    else
      self.landing = nil
    end

    for _, window in ipairs(windows) do
      if landing == true or landing == window.win_id then self:land(window) end
    end
  elseif not loading then
    self.following:sync_all(windows)
  end

  self.document:decorate_visible()

  if not loading then motion.settle(self) end

  self:update_plan()

  if state.running or state.loading or next(state.active) or #(state.asks or {}) > 0 then self.live = true end

  self.cost = Timer.now() - self.rendered
  return true
end

function TranscriptView:reveal(row)
  return motion.reveal(self, row)
end

function TranscriptView:toggle_reveal(block)
  return self.document:toggle_reveal(block)
end

function TranscriptView:reserve(window)
  local status = self.document and self.document.status
  local needed = status and #status.lines + 1 or 0

  if self.composer and self.composer.is_open(self.session) then return needed end

  return math.max(sticky_bottom.margin(window), needed)
end

function TranscriptView:_step()
  if not self.buffer:is_valid() then
    self.live = false
    return
  end

  local activity = self:active_now()
  local active, snapshot = activity.active, activity.snapshot

  if
    not self.session:running()
    and not self.session:loading()
    and not next(active)
    and #asks.asks_of(self.session) == 0
  then
    self.live = false
    self:_render_frame()
    return
  end

  self.frame = self.frame + 1

  for _, window in ipairs(self:windows()) do
    self:set_winbar(window)
  end

  self.document:tick(self:state(active, snapshot))
  self:sync()
end

function TranscriptView:beat()
  if self.live then return self:_step() end

  self:watch()
end

function TranscriptView:resume()
  if self.disposed or clock.has(self.beat_key) or not self:is_shown() then return end

  clock.add(self.beat_key, function()
    if self.disposed or not self:is_shown() then
      self:pause()

      return false
    end

    self:beat()

    return self.live
  end, {
    rate = clock.RATE.step,
    on_error = function(err)
      self.live = false
      console.notify_now('Agent: the transcript stopped animating: ' .. tostring(err), 'warn')
    end,
  })
end

function TranscriptView:render()
  if self:_render_frame() then self:resume() end
end

function TranscriptView:tick()
  local ok, err = pcall(self._step, self)

  if not ok then
    self.live = false
    console.notify_now('Agent: the transcript stopped animating: ' .. tostring(err), 'warn')
  end
end

function TranscriptView:announce_waiting()
  self.notice:announce()
end

function TranscriptView:reset_projections(opts)
  self.cache = {}
  self.fleet_folds = {}
  self.subagent_folds = {}
  self._fleet_keys = {}
  self.stream_event = nil
  self.document.revealed = {}
  if self.effects and self.effects.fade then self.effects.fade:reset() end
  if opts and opts.reset_edits and self.edits then self.edits:reset() end
  if opts and opts.reset_plan then plans.reset(self.plan) end

  return self
end

function TranscriptView:schedule(update)
  if self.disposed then return end
  if update ~= self.stream_event then self.stream_event = nil end
  self.dirty = true

  if self.scheduled then return end

  local function render()
    if self.pending_frame == render then self:render() end
  end

  self.scheduled = true
  self.pending_frame = render

  local frame = math.max(settings.transcript:get('frame_ms'), (self.cost or 0) * 2)
  if self:_is_hydrating() then frame = math.max(frame, 100) end
  local wait = self.rendered and frame - (Timer.now() - self.rendered) or 0

  if wait > 0 then
    self.pacer:after(wait, render)
  else
    Timer.schedule(render)
  end
end

function TranscriptView:on_event(update)
  local kind = update.kind

  if kind == EVENT.title then pcall(self.buffer.set_name, self.buffer, TranscriptView.buffer_name(self.session)) end
  if kind == NOTICE.reset then self:reset_projections() end

  if kind == NOTICE.loaded then
    local was_previewed = self._previewed == true
    self._previewed = nil
    self.scheduled = false
    self.pending_frame = nil
    self.pacer:stop()
    self.landing = true
    if was_previewed then
      self.stream_event = nil
    else
      self:reset_projections({ reset_edits = true, reset_plan = true })
    end
  end
  if kind == NOTICE.waiting then self:announce_waiting() end

  self:schedule(update)
end

function TranscriptView:enter(window)
  self.landing = window.win_id

  if self.dirty then
    self:render()
  else
    self.landing = nil
    self:land(window)
  end
end

function TranscriptView:on_show()
  self.buffer:set_option('buflisted', true)
  self:resume()
  self:style(Window.get_current())
  self:fold_subagents()

  if self.document:stale() then
    self.document:reset()
    self.dirty = true
  end

  if self:diff_layout() ~= self.layout then self.dirty = true end

  if self.opening then return end

  local window = Window.get_current()

  if self.following:holds(window) then
    if self.dirty then
      self:render()
    else
      self.document:decorate_visible()
      self:sync()
    end
  else
    self:enter(window)
  end
end

function TranscriptView:follow(window)
  self.following:follow(window)
  self.document:decorate_visible()
end

function TranscriptView:scroll(direction, page)
  local window = Window.get_current()
  local count = keymap.get_count()
  local height = window:get_height()
  local step = count > 0 and count or (page and math.max(1, height - 2) or math.max(1, math.floor(height / 2)))

  motion.scroll(self, window, direction * step)
end

function TranscriptView:expand()
  if self.expanded then return false end

  self.expanded = true
  self.stream_event = nil
  self.dirty = true
  self:render()

  return true
end

function TranscriptView:show_in(window)
  self.opening = true
  window:set_buffer(self.buffer)
  self.opening = false
  self:enter(window)
end

function TranscriptView:map(lhs, callback, desc, opts)
  keymap.buffer_set(
    self.buffer,
    { mode = opts and opts.mode or 'n', key = lhs, desc = desc, expr = opts and opts.expr },
    callback
  )
end

function TranscriptView:bind(actions)
  local session = self.session
  local insert_like = { I = true, A = true }

  for _, lhs in ipairs(settings.keymaps:get('transcript').write) do
    self:map(lhs, function()
      if not self.composer then return end
      self.composer.open(session, {
        insert = true,
        display = self.display,
        selection = context.select(self.source, Window.get_current(), self),
      })
    end, 'Write to this session', { mode = insert_like[lhs] and { 'n', 'x' } or 'n' })
  end

  for _, binding in ipairs(actions) do
    self:map(binding[1], binding[2], binding[3], binding[4])
  end

  local keys = core_list.extend({ settings.keymaps:get('transcript').decline }, asks.KEYS)

  for _, key in ipairs(keys) do
    self:map(key, function()
      local choice = asks.choice(session, key)
      if not choice or not choice.choice then return key end

      Timer.schedule(function()
        local resolved = asks.resolve_choice_key(session, choice)
        if not resolved then return end
        local answer = asks.answer(session, resolved)
        local prompt = answer and answer.pending
        if prompt and prompt.follow then prompt:follow(self, answer.answer) end
      end)

      return ''
    end, 'Answer the agent\'s question with choice ' .. key, { expr = true })
  end
end

function TranscriptView:resolve(kind, text)
  local target = links.resolve(kind, text, self.session.dir)

  return target and { icon = links.icon(target) } or nil
end

function TranscriptView:jump(direction)
  return commands.jump(self, direction)
end

function TranscriptView:activate()
  return commands.activate(self)
end

function TranscriptView:dismiss_queued()
  return commands.dismiss_queued(self)
end

function TranscriptView:open_target()
  return commands.open_target(self)
end

function TranscriptView:run_block_action(key)
  return commands.run_block_action(self, key)
end

function TranscriptView:path_at()
  return commands.path_at(self)
end

function TranscriptView:git_diff()
  return commands.git_diff(self)
end

function TranscriptView:fork_point(row)
  return commands.fork_point(self, row)
end

function TranscriptView:fork()
  return commands.fork(self)
end

function TranscriptView:yank_token(block)
  return commands.yank_token(self, block)
end

function TranscriptView:yank_block(block, name)
  return commands.yank_block(self, block, name)
end

function TranscriptView:yank(name)
  return commands.yank(self, name)
end

function TranscriptView:pick_model()
  return commands.pick_model(self)
end

function TranscriptView:fold_tools(close)
  return commands.fold_tools(self, close)
end

function TranscriptView:show_help()
  return commands.show_help(self)
end

function TranscriptView:show_permissions()
  return commands.show_permissions(self)
end

function TranscriptView.report(ok, why)
  if not ok and why then notice.info(why) end

  return ok
end

function TranscriptView:bindings()
  return bindings.bindings(self)
end

function TranscriptView:dispose()
  if self.disposed then return end

  self.disposed = true
  self.scheduled = false
  self.pending_frame = nil
  self.stream_event = nil

  if self.unsubscribe then self.unsubscribe() end
  if self.unfleet then self.unfleet() end
  if self.unwatch then self.unwatch() end

  client.unfollow(self.session)
  plans.hide(self.plan)
  if self.notice then self.notice:dismiss() end
  self:pause()
  self.pacer:close()
  self.animator.close()

  if self.group then self.group.dispose() end

  local buffer = self.buffer

  Timer.schedule(function()
    if Buffer.exists(buffer.bufnr) then pcall(buffer.delete, buffer, { force = true }) end
  end)
end

function TranscriptView:mount(callbacks)
  callbacks = callbacks or {}

  self.document.renderer.resolve = function(kind, text)
    return self:resolve(kind, text)
  end
  self.document.on_decorate = function()
    if not self.disposed then self:sync() end
  end

  self.unsubscribe = self.session:subscribe(function(update)
    self:on_event(update)
  end)
  self.unfleet = client.on({ 'start', 'event', 'close' }, function(session)
    if
      not self.disposed
      and session
      and session ~= self.session
      and (session.parent == self.session.key or self._fleet_keys[session.key])
    then
      self:schedule()
    end
  end)
  self.unwatch = settings.composer:on_change(function()
    if not self.disposed then self:sync() end
  end)

  local function relayout()
    if not self.disposed and self:diff_layout() ~= self.layout then self:schedule() end
  end

  self.group = event.augroup('agent_ui.transcript.' .. self.bufnr)
  self.group.on('BufWinEnter', function()
    self:on_show()
  end, { buffer = self.buffer })

  self.group.on('WinClosed', function(args)
    local win_id = tonumber(args.match)

    if win_id then self.following:forget(win_id) end
  end)
  self.group.on({ 'WinResized', 'TabEnter' }, function()
    self:resume()
    self.document:resize()
    self:sync()
    self:update_plan()
    relayout()
  end)
  self.group.on('WinScrolled', function()
    if
      self.disposed
      or self.following.applying
      or (self.effects and self.effects.scroll and self.effects.scroll.stepping)
    then
      return
    end

    local windows = self:windows()
    local scrolled = false

    for _, window in ipairs(windows) do
      if window:has_scrolled() then
        scrolled = true
        break
      end
    end

    if not scrolled then return end

    if self.live then
      self:sync(windows)
    else
      self:watch(windows)
    end
  end)
  self.group.on('CursorMoved', function()
    hints.show(self)
  end, { buffer = self.buffer })
  self.group.on('BufWinLeave', function()
    self.following:observe_all(self:windows())

    Timer.schedule(function()
      if self.disposed then return end

      self:update_plan()

      if not self:is_shown() then self:pause() end
    end)
  end, { buffer = self.buffer })
  self.group.on('BufEnter', function()
    if callbacks.on_enter then callbacks.on_enter(self) end
  end, { buffer = self.buffer })
  self.group.on({ 'BufUnload', 'BufDelete', 'BufWipeout' }, function()
    self:dispose()
    if callbacks.on_dispose then callbacks.on_dispose(self) end
  end, { buffer = self.buffer, once = true })

  client.follow(self.session, {
    visible = function()
      return self.buffer:is_valid() and self:is_visible()
    end,
  })

  self:render()

  return self
end

return TranscriptView
