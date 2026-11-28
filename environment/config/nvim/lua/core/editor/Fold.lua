local Fold = {}

function Fold.lnum()
  return vim.v.lnum
end

function Fold.range()
  return vim.v.foldstart, vim.v.foldend
end

return Fold
