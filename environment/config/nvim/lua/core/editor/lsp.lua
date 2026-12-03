local lsp = {}

function lsp.clients(opts)
  return vim.lsp.get_clients(opts)
end

function lsp.client(id)
  return vim.lsp.get_client_by_id(id)
end

function lsp.request_sync(buf, method, params, timeout)
  return vim.lsp.buf_request_sync(buf, method, params, timeout)
end

function lsp.request_all(buf, method, build_params, handler)
  return vim.lsp.buf_request_all(buf, method, build_params, handler)
end

function lsp.position_params(encoding)
  return vim.lsp.util.make_position_params(0, encoding)
end

function lsp.locations_to_items(locations, encoding)
  return vim.lsp.util.locations_to_items(locations, encoding)
end

function lsp.markdown_lines(contents)
  local lines = vim.lsp.util.convert_input_to_markdown_lines(contents)

  while #lines > 0 and lines[#lines]:match('^%s*$') do
    lines[#lines] = nil
  end

  while #lines > 0 and lines[1]:match('^%s*$') do
    table.remove(lines, 1)
  end

  return lines
end

function lsp.uri_from_bufnr(buf)
  if vim.uri then return vim.uri.from_buf(buf) end

  return vim.uri_from_bufnr(buf)
end

function lsp.uri_to_fname(uri)
  if vim.uri then return vim.uri.to_fname(uri) end

  return vim.uri_to_fname(uri)
end

return lsp
