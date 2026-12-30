local check = {}

---@class architecture.CheckModule
---@field path string

---@alias architecture.Report fun(line: integer, message: string, key?: string)

---@class architecture.CheckOptions
---@field allow? table<string, true|integer>
---@field allowlist_name? string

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

check.modules = check.check_modules

return check
