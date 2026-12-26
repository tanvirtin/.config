local fs = require('core.system.fs')
local sources = require('sources')
local list = require('core.utils.list')

return {
  name = 'files',
  description = 'Files under the cwd (or path), .gitignore respected; query fuzzy-matches the path.',
  collect = function(query, opts, emit, done)
    local root = fs.normalize(opts.cwd or fs.local_cwd())
    local items = {}

    return sources.lines({ 'rg', '--files', '--hidden', '--glob', '!.git' }, { cwd = root }, function(line)
      return { kind = 'file', path = root .. '/' .. line, label = line }
    end, function(batch)
      if query == '' then return emit(batch) end
      list.extend(items, batch)
    end, function(err)
      if query ~= '' then emit(sources.filter(items, query)) end
      done(err)
    end)
  end,
}
