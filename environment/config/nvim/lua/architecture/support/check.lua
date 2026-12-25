local check = {}

---@class architecture.CheckModule
---@field path string

---@alias architecture.Report fun(line: integer, message: string, key?: string)

---@class architecture.CheckOptions
---@field allow? table<string, true|integer>
---@field allowlist_name? string

---@class architecture.BudgetOptions
---@field budgets? table<string, integer>
---@field budget_name? string

function check.get_root(path)
  local lua_root = path:match('^lua/([^/]+)/')
  if lua_root then return 'lua/' .. lua_root end
  if path:match('^lua/[^/]+$') then return path end

  local top_dir = path:match('^([^/]+)/')
  if top_dir then return top_dir end

  return path
end

---@generic M: architecture.CheckModule
---@param modules M[]
---@param inspect fun(module: M, report: architecture.Report)
---@param options? architecture.CheckOptions
---@return string[]
function check.check_modules(modules, inspect, options)
  options = options or {}
  local remaining = {}
  local diagnostics = {}

  for key, count in pairs(options.allow or {}) do
    remaining[key] = count == true and 1 or count
  end

  for _, module in ipairs(modules) do
    inspect(module, function(line, message, key)
      key = key or module.path
      local count = remaining[key]

      if count and count > 0 then
        remaining[key] = count - 1
      else
        diagnostics[#diagnostics + 1] = string.format('%s:%d: %s', module.path, line, message)
      end
    end)
  end

  for key, count in pairs(remaining) do
    if count > 0 then
      diagnostics[#diagnostics + 1] =
        string.format('%s: remove %d unused entries from %s', key, count, options.allowlist_name or 'the allowlist')
    end
  end

  table.sort(diagnostics)
  return diagnostics
end

---@generic M: architecture.CheckModule
---@param modules M[]
---@param inspect fun(module: M, report: architecture.Report)
---@param options? architecture.BudgetOptions
---@return string[]
function check.check_budgets(modules, inspect, options)
  options = options or {}
  local budgets = options.budgets or {}
  local name = options.budget_name or 'budgets'
  local by_root = {}

  for _, module in ipairs(modules) do
    local root = check.get_root(module.path)

    inspect(module, function(line, message)
      by_root[root] = by_root[root] or {}
      by_root[root][#by_root[root] + 1] = string.format('%s:%d: %s', module.path, line, message)
    end)
  end

  local diagnostics = {}

  for root, findings in pairs(by_root) do
    local limit = budgets[root] or 0

    if #findings > limit then
      if limit > 0 then
        diagnostics[#diagnostics + 1] =
          string.format('%s: %d violations exceed budget %d in %s', root, #findings, limit, name)
      end

      for _, entry in ipairs(findings) do
        diagnostics[#diagnostics + 1] = entry
      end
    elseif #findings < limit then
      diagnostics[#diagnostics + 1] =
        string.format('%s: reduce budget in %s from %d to %d', root, name, limit, #findings)
    end
  end

  for root, limit in pairs(budgets) do
    if limit > 0 and not by_root[root] then
      diagnostics[#diagnostics + 1] = string.format('%s: remove budget entry from %s (now at 0)', root, name)
    end
  end

  table.sort(diagnostics)
  return diagnostics
end

check.modules = check.check_modules

return check
