local eq = assert.are.same

local source = require('architecture.support.source')

local ALLOWED = {
  '^%-%-%-@',
  '^%-%-%s*luacheck:',
  '^%-%-%s*stylua:',
}

local function allowed(comment)
  for _, pattern in ipairs(ALLOWED) do
    if comment:match(pattern) then return true end
  end

  return false
end

local function files()
  local out = {}

  vim.list_extend(out, vim.fn.globpath('lua', '**/*.lua', false, true))
  vim.list_extend(out, vim.fn.globpath('bench', '**/*.lua', false, true))
  vim.list_extend(out, vim.fn.globpath('scripts', '**/*.lua', false, true))

  if vim.fn.filereadable('init.lua') == 1 then out[#out + 1] = 'init.lua' end

  return out
end

describe('comments:', function()
  it('keeps code self-explanatory, allowing only annotations and tool directives', function()
    local found = {}

    for _, path in ipairs(files()) do
      if not path:match('^lua/vendor/') then
        local text = table.concat(vim.fn.readfile(path), '\n')
        local root = source.tree(text)

        source.walk(root, function(node)
          if node:type() ~= 'comment' then return end

          local comment = source.text(node, text)

          if not allowed(comment) then
            found[#found + 1] = string.format('%s:%d: %s', path, source.line(node), comment:gsub('%s+', ' '):sub(1, 80))
          end
        end)
      end
    end

    table.sort(found)
    eq({}, found)
  end)
end)
