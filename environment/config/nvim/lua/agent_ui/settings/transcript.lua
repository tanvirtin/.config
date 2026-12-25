local Config = require('core.Config')
local tokens = require('ui.design.motion')

return Config({
  flash_ms = tokens.DURATION.slow,
  fade_ms = tokens.DURATION.fast,
  scroll_ms = tokens.DURATION.fast,
  fade_rows = 40,
  frame_ms = 16,
  margin_screens = 2,
  preview_lines = 1,
  output_max = 200,
  read_output_lines = 20,
  request_preview = 80,
  live_turns = 50,
  diff_context = 3,
  diff_preview_lines = 12,
  diff_layout = 'auto',
  diff_overflow = 'truncate',
  argument_max = 120,
  hints = true,
})
