return function(deps)
  local sanitize = deps.sanitize
  local ensure_line = deps.ensure_line

  local function append(ctx, text, fill, bold)
    local clean = sanitize(text)
    local row = ctx.inline_row or (#ctx.lines + 1)
    ensure_line(ctx, row)
    if clean == '' then return row end
    local line = ctx.lines[row]
    if ctx.pending_gap and ctx.pending_gap_row == row then
      line = line .. ctx.pending_gap
      ctx.pending_gap = nil
      ctx.pending_gap_row = nil
    end
    local col_start = #line
    line = line .. clean
    ctx.lines[row] = line
    if fill or bold then
      ctx.highlights[#ctx.highlights + 1] = {
        row = row - 1,
        col_start = col_start,
        col_end = #line,
        fill = fill,
        bold = bold == true,
      }
    end
    return row
  end

  return { append = append }
end
