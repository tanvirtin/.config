local object = require('core.utils.object')
local policy = require('acp.policy')
local errors = require('agent.errors')
local deferral = require('agent.tools.deferral')
local SessionUpdateEncoder = require('agent.acp.SessionUpdateEncoder')

local tool_guard = {}

function tool_guard.resolve_risk(tool)
  if tool.risk == policy.RISK.destructive or tool.always_ask == true then return policy.RISK.destructive end
  if tool.risk == policy.RISK.read or tool.requires_approval == false then return policy.RISK.read end
  if tool.risk == policy.RISK.write then return policy.RISK.write end

  return policy.RISK.exec
end

function tool_guard.evaluate(tool, session)
  local effective = policy.get_effective(session.mode, session.ceiling)

  return policy.evaluate(effective, { risk = tool_guard.resolve_risk(tool) }).action
end

function tool_guard.describe_denial(tool, session)
  if session.mode == policy.MODE.plan or policy.is_read_only(session.ceiling) then
    return tool.name .. ' is not allowed in plan mode'
  end

  return tool.name .. ' is not allowed by session policy'
end

function tool_guard._build_runner(tool, session, run)
  return function(arguments, call, context)
    local action = tool_guard.evaluate(tool, session)
    if action == policy.ACTION.deny then errors.raise('ToolDenied', tool_guard.describe_denial(tool, session)) end
    local approved = session.turn and call and session.turn.approved_calls[call.tool_call_id] == true
    if not approved and action == policy.ACTION.ask then deferral.request_approval() end

    local ok, result = pcall(run, arguments, call, context)
    if not ok then
      if errors.is(result) then error(result, 0) end
      errors.raise('ToolFailed', tostring(result))
    end

    return result
  end
end

function tool_guard.guard(tool, session)
  local run = tool.run

  assert(tool.requirement_kind ~= 'external_result', 'Native ACP tools cannot require an external result')
  tool.sequential = true
  tool.requirement_kind = tool_guard.evaluate(tool, session) == policy.ACTION.ask and 'approval' or nil
  tool.run = tool_guard._build_runner(tool, session, run)

  return tool
end

function tool_guard.build_tools(provider_fn, session_id, session)
  local tools, by_name = {}, {}
  local tool_opts = {
    read_only = policy.is_read_only(session.ceiling) or session.mode == policy.MODE.plan,
    ceiling = session.ceiling,
    tools = session.allowed_tools,
  }

  for _, tool in ipairs(provider_fn and provider_fn(session_id, session.cwd, tool_opts) or {}) do
    local guarded = tool_guard.guard(object.deep_copy(tool), session)
    if tool_guard.evaluate(guarded, session) ~= policy.ACTION.deny then
      tools[#tools + 1] = guarded
      by_name[guarded.name] = guarded
    end
  end

  return { tools = tools, by_name = by_name }
end

function tool_guard.sync_requirements(tools, session)
  for _, tool in ipairs(tools) do
    tool.requirement_kind = tool_guard.evaluate(tool, session) == policy.ACTION.ask and 'approval' or nil
  end
end

function tool_guard.build_permission_details(tool, pending, call)
  if not tool.build_permission_request then return nil, 'Tool permission details are unavailable' end

  local request, problem = tool.build_permission_request(object.deep_copy(pending.arguments))
  if not request then return nil, tostring(problem) end

  if call.ui_visibility == 'private' or call.ui_visibility == 'redacted' then
    request = { title = tool.name }
  else
    request.rawInput = object.deep_copy(pending.arguments)
  end
  request.name = tool.name

  return SessionUpdateEncoder.describe_tool(tool, request)
end

return tool_guard
