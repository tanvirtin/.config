local budgets = {}

function budgets.read(name, default)
  local raw = os.getenv(name)
  if not raw or raw == '' then return default end
  local limit = tonumber(raw)
  assert(limit and limit >= 0 and limit < math.huge, 'invalid budget ' .. name)
  return limit
end

local resources = {
  retained_heap = { unit = 'KiB', limit = 1024 },
  retained_buffers = { unit = 'buffers', limit = 0 },
  retained_windows = { unit = 'windows', limit = 0 },
  retained_subscribers = { unit = 'subscriptions', limit = 0 },
  retained_timers = { unit = 'timers', limit = 0 },
}

budgets.composer = {
  composer_p99 = { unit = 'ms', limit = 16.67 },
  composer_open = { unit = 'ms', target = 2, limit = budgets.read('COMPOSER_BUDGET_MS', 10) },
  winbar_cached = { unit = 'ms', target = 0.05, limit = 0.2 },
}

budgets.lifecycle = {
  retained_objects = { unit = 'objects', limit = 0 },
  scratch_overhead = { unit = 'ms', target = 0.05, limit = 0.2 },
  context_bytes = { unit = 'bytes', limit = 12288 },
  context_mismatches = { unit = 'turns', limit = 0 },
  private_context = { unit = 'turns', limit = 0 },
  unsettled_requests = { unit = 'requests', limit = 0 },
  duplicate_closures = { unit = 'events', limit = 0 },
}

for name, policy in pairs(resources) do
  budgets.composer[name] = policy
  budgets.lifecycle[name] = policy
end

budgets.stream = {
  idle_subscription = { unit = 'subscriptions', limit = 0 },
  reply_p99 = { unit = 'ms', limit = 16.67 },
  thought_p99 = { unit = 'ms', limit = 16.67 },
  transcript_open = { unit = 'ms', limit = budgets.read('BENCH_BUDGET_MS', 150) },
  reply_late = { unit = 'ms', target = 0.5, limit = 6 },
  reply_growth = { unit = 'x', limit = budgets.read('STREAM_GROWTH', 2) },
  thought_growth = { unit = 'x', limit = budgets.read('STREAM_GROWTH', 2) },
  animation_tick = { unit = 'ms', target = 0.1, limit = budgets.read('TICK_BUDGET_MS', 2) },
  frame_uploads = { unit = 'uploads', limit = 0 },
  frame_highlights = { unit = 'definitions', limit = 0 },
  render_mismatch = { unit = 'mismatches', limit = 0 },
  first_token = { unit = 'ms', limit = budgets.read('TTFT_BUDGET_MS', 2) },
  tool_call = { unit = 'ms', target = 0.1, limit = budgets.read('TOOL_BUDGET_MS', 1) },
  relay_overhead = { unit = 'ms', target = 0.3, limit = 5 },
}

return budgets
