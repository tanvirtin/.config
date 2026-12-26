local Fold = {}

function Fold.lnum()
  return vim.v.lnum
end

function Fold.range()
  return { first = vim.v.foldstart, last = vim.v.foldend }
end

return Fold
