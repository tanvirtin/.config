local diagnostics = {}

function diagnostics.get(buf, opts)
  return vim.diagnostic.get(buf, opts)
end

return diagnostics
