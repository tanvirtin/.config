local dataclass = require('core.dataclass')

local Block

local KIND = dataclass.enum({
  'title',
  'collapsed',
  'prompt',
  'message',
  'thought',
  'tool',
  'diff',
  'plan',
  'note',
  'stop',
  'fleet',
  'queued',
})

local STRING, NUMBER, BOOLEAN, TABLE =
  { type = 'string' }, { type = 'number' }, { type = 'boolean' }, { type = 'table' }

Block = dataclass.define('Block', {
  kind = { type = 'string', required = true, enum = KIND },
  lines = { type = 'table', required = true },
  text = STRING,
  first_event = NUMBER,
  last_event = NUMBER,
  live = BOOLEAN,
  steered = BOOLEAN,
  steer_waiting = BOOLEAN,
  from = STRING,
  lead = BOOLEAN,
  selections = NUMBER,
  attached = BOOLEAN,
  first_child = BOOLEAN,
  last_child = BOOLEAN,
  open_parent = BOOLEAN,
  settled = BOOLEAN,
  sibling = NUMBER,
  siblings = NUMBER,
  indented = BOOLEAN,
  tight = BOOLEAN,
  frame_top = BOOLEAN,
  frame_bottom = BOOLEAN,
  label = STRING,
  message_id = STRING,
  event = NUMBER,
  denied = STRING,
  interrupted = BOOLEAN,
  statuses = TABLE,
  id = STRING,
  parent = STRING,
  depth = NUMBER,
  nested = NUMBER,
  path = STRING,
  patch = TABLE,
  whole = BOOLEAN,
  edit = TABLE,
  name = STRING,
  argument = STRING,
  status = STRING,
  category = STRING,
  locations = TABLE,
  links = TABLE,
  output = STRING,
  lang = STRING,
  ansi = TABLE,
  folds = TABLE,
  added = NUMBER,
  removed = NUMBER,
  started = NUMBER,
  finished = NUMBER,
  reason = STRING,
  duration = NUMBER,
  tools = NUMBER,
  files = NUMBER,
  grouped = NUMBER,
  start = NUMBER,
  finish = NUMBER,
  index = NUMBER,
  tool = STRING,
  input = TABLE,
  members = TABLE,
  digest = STRING,
  slot = NUMBER,
})

Block.KIND = KIND

Block.DIFF_HEADER = 2

function Block.file_line(block, row)
  local entry = block.patch and block.whole and block.patch.rows[row - block.start - Block.DIFF_HEADER + 1]

  return entry and (entry.new_lnum or entry.old_lnum) or nil
end

Block.STATUS = dataclass.enum({ 'pending', 'in_progress', 'completed', 'failed' })

Block.NOTE = dataclass.enum({ 'answered', 'opened', 'done', 'declined', 'cancelled', 'restarting', 'restarted' })

Block.SETTLED_NOTES = {
  [Block.NOTE.answered] = true,
  [Block.NOTE.opened] = true,
  [Block.NOTE.done] = true,
  [Block.NOTE.restarting] = true,
  [Block.NOTE.restarted] = true,
}

Block.CATEGORY = dataclass.enum({ 'read', 'edit', 'delete', 'move', 'search', 'execute', 'think', 'fetch', 'other' })

function Block.make(kind, lines, fields)
  local all = { kind = kind, lines = lines }

  for key, value in pairs(fields or {}) do
    all[key] = value
  end

  return Block(all)
end

function Block.clone(block, extra)
  local copy = {}

  for key, value in pairs(block) do
    copy[key] = value
  end

  for key, value in pairs(extra or {}) do
    copy[key] = value
  end

  return Block(copy)
end

return Block
