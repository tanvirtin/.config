local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local str = lazy('core.utils.str')
local agents = require('agent_ui.agents')
local permission = require('agent_ui.types.permission')
local json_text = require('agent_ui.permissions.json_text')

local rules = {}

rules.FORMATS = agents.RULE_FORMATS

function rules._find_spec(agent)
  local spec = type(agent) == 'table' and agent.permission_rules or nil

  if type(spec) ~= 'table' or not agents.get_rule_format(spec.format) then return nil end

  return spec
end

function rules._read_file(path)
  local lines = fs.read_file(path)

  return lines and table.concat(lines, '\n') or nil
end

function rules.is_supported(agent)
  return rules._find_spec(agent) ~= nil
end

function rules.get_paths(agent, dir)
  local spec = rules._find_spec(agent)
  local out = {}

  for _, path in ipairs(spec and spec.paths or {}) do
    local expanded = fs.expand(path)

    if expanded:sub(1, 1) ~= '/' then expanded = fs.joinpath(dir, expanded) end

    out[#out + 1] = fs.normalize(expanded)
  end

  return out
end

function rules.load(agent, dir)
  local spec = rules._find_spec(agent)
  local found_rules, problems = {}, {}

  if not spec then return { rules = found_rules, problems = problems } end

  local format = agents.get_rule_format(spec.format)

  for _, path in ipairs(rules.get_paths(agent, dir)) do
    local text = rules._read_file(path)

    if text then
      local found, why = format.read(text)

      if found then
        for _, rule in ipairs(found) do
          local parsed_rule = format.parse(rule.text)
          local tool, content = parsed_rule and parsed_rule.tool, parsed_rule and parsed_rule.content

          found_rules[#found_rules + 1] = permission.Rule({
            text = rule.text,
            tool = tool,
            content = content,
            behavior = rule.behavior,
            path = path,
            format = spec.format,
          })
        end
      else
        problems[#problems + 1] = string.format('%s: %s', fs.display(path), why)
      end
    end
  end

  return { rules = found_rules, problems = problems }
end

function rules.remove(rule)
  local format = agents.get_rule_format(rule.format)

  if not format then return nil, 'no format ' .. tostring(rule.format) end

  local text = rules._read_file(rule.path)

  if not text then return nil, fs.display(rule.path) .. ' is gone' end

  local edited, why
  if type(format.remove) == 'function' then
    edited, why = format.remove(text, rule.behavior, rule.text)
  elseif type(format.get_path) == 'function' then
    edited, why = json_text.remove(text, format.get_path(rule.behavior), rule.text)
  else
    return nil, 'no remover for format ' .. tostring(rule.format)
  end

  if not edited then return nil, why end

  local _, err = fs.write_file(rule.path, str.split(edited, '\n', { plain = true }))

  if err then return nil, table.concat(err, '; ') end

  return true
end

return rules
