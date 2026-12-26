local lazy = require('core.lazy')

local fs = require('core.system.fs')
local Timer = require('core.Timer')
local str = require('core.utils.str')
local Window = require('core.editor.Window')
local lsp = require('core.editor.lsp')
local sources = lazy('sources')

local METHODS = {
  definition = 'textDocument/definition',
  references = 'textDocument/references',
  type_definition = 'textDocument/typeDefinition',
  implementation = 'textDocument/implementation',
}

local lsp_source = {
  name = 'lsp',
  description = 'LSP locations at a position: opts.method is definition, references, type_definition or implementation.',
  methods = METHODS,
}

function lsp_source._resolve_position(opts)
  if opts.buf and opts.line then return { buffer = opts.buf, row = opts.line - 1, col = (opts.col or 1) - 1 } end

  local win = Window.get_current()
  local cursor = win:get_cursor()

  return { buffer = win:get_buffer().bufnr, row = cursor[1] - 1, col = cursor[2] }
end

function lsp_source.collect(query, opts, emit, done)
  local method = METHODS[opts.method or 'definition']

  if not method then
    Timer.schedule(function()
      done('unknown LSP method: ' .. tostring(opts.method))
    end)
    return function() end
  end

  local buffer_result = lsp_source._resolve_position(opts)
  local buf, row, col = buffer_result.buffer, buffer_result.row, buffer_result.col

  if #lsp.clients({ bufnr = buf, method = method }) == 0 then
    Timer.schedule(function()
      done('no language server attached to this buffer supports ' .. method)
    end)
    return function() end
  end

  local cancelled = false
  local cancel = lsp.request_all(buf, method, function(client)
    local params = lsp.position_params(client.offset_encoding)

    params.position = { line = row, character = col }
    params.textDocument = { uri = lsp.uri_from_bufnr(buf) }
    if method == METHODS.references then params.context = { includeDeclaration = true } end

    return params
  end, function(results)
    if cancelled then return end

    local items = {}

    for client_id, response in pairs(results or {}) do
      local client = lsp.client(client_id)
      local result = response.result

      if result and client then
        if result.uri or result.targetUri then result = { result } end

        for _, entry in ipairs(lsp.locations_to_items(result, client.offset_encoding)) do
          items[#items + 1] = {
            kind = 'location',
            path = entry.filename,
            line = entry.lnum,
            col = entry.col,
            text = entry.text,
            label = string.format('%s:%d  %s', fs.display(entry.filename), entry.lnum, str.trim(entry.text or '')),
          }
        end
      end
    end

    if query ~= '' then items = sources.filter(items, query) end

    emit(items)
    done()
  end)

  return function()
    cancelled = true
    if type(cancel) == 'function' then pcall(cancel) end
  end
end

return lsp_source
