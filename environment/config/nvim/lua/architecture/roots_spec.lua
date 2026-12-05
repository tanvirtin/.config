local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

-- Raw vim.* accesses in a module, minus the utility helpers that are too small
-- to be worth wrapping.
local function raw(module)
  local counts = {}

  for _, access in ipairs(source.vim_accesses(module.root, module.source)) do
    if not rules.UTILITY[access.name] then counts[access.name] = (counts[access.name] or 0) + 1 end
  end

  return counts
end

describe('the editor tools, surfaces, sources and ui:', function()
  it('reach Neovim through core, except where the file exists to be raw', function()
    local over = {}

    for _, root in ipairs(rules.ROOTS) do
      for _, module in ipairs(project.scan(root)) do
        if not rules.RAW_BY_DESIGN[module.path] then
          local counts = raw(module)
          local allowed = rules.ROOT_ALLOWED[module.path] or {}

          for name, count in pairs(counts) do
            local budget = allowed[name] or 0

            if count > budget then
              over[#over + 1] = string.format('%s: %d vim.%s (allowed %d)', module.path, count, name, budget)
            end
          end
        end
      end
    end

    table.sort(over)
    eq({}, over)
  end)

  it('keeps the root allowlist tight, so every removal is locked in', function()
    local loose = {}

    for path, allowed in pairs(rules.ROOT_ALLOWED) do
      local module = project.load(path)
      local counts = raw(module)

      for name, budget in pairs(allowed) do
        if (counts[name] or 0) < budget then
          loose[#loose + 1] = string.format('%s: allowed %d vim.%s, now %d', path, budget, name, counts[name] or 0)
        end
      end
    end

    table.sort(loose)
    eq({}, loose)
  end)

  it('names only files that exist in the raw-by-design and root allowlists', function()
    local missing = {}

    for path in pairs(rules.RAW_BY_DESIGN) do
      if vim.fn.filereadable(path) ~= 1 then missing[#missing + 1] = path end
    end

    for path in pairs(rules.ROOT_ALLOWED) do
      if vim.fn.filereadable(path) ~= 1 then missing[#missing + 1] = path end
    end

    table.sort(missing)
    eq({}, missing)
  end)

  it('never reach up into the harness', function()
    local found = {}

    for _, root in ipairs(rules.ROOTS) do
      for _, module in ipairs(project.scan(root)) do
        for _, require in ipairs(module.requires) do
          if require.literal and rules.prefix(require.name, 'harness') then
            found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
          end
        end
      end
    end

    eq({}, found)
  end)
end)
