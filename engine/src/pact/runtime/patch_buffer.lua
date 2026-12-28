return function(deps)
  local vim = _G.vim
  local ensure_hl = deps.ensure_hl

  local function same_highlights(prev_list, next_list)
    if prev_list == next_list then return true end
    local prev_n = prev_list and #prev_list or 0
    local next_n = next_list and #next_list or 0
    if prev_n ~= next_n then return false end
    for i = 1, prev_n do
      local a, b = prev_list[i], next_list[i]
      if a.col_start ~= b.col_start or a.col_end ~= b.col_end or a.fill ~= b.fill or a.bold ~= b.bold then
        return false
      end
    end
    return true
  end

  local function delete_row_marks(buf, ns, ids)
    if not ids then return end
    for i = 1, #ids do
      pcall(vim.api.nvim_buf_del_extmark, buf, ns, ids[i])
    end
  end

  local function patch_buffer(buf, ns, handle, raw_lines, highlights)
    local lines = (raw_lines and #raw_lines > 0) and raw_lines or { '' }
    local new_n = #lines
    local state = handle._patch_state
    if not state or state.buf ~= buf then
      state = { buf = buf, lines = nil, hl_by_row = {}, mark_by_row = {} }
      handle._patch_state = state
    end

    local prev = state.lines
    local old_n = prev and #prev or 0
    local full_sync = (prev == nil) or (vim.api.nvim_buf_line_count(buf) ~= old_n)
    local prefix, suffix = 1, 0
    local lines_changed = false
    local marks_changed = false

    if full_sync then
      lines_changed = true
      marks_changed = true
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.bo[buf].modifiable = false
      for _, ids in pairs(state.mark_by_row) do
        delete_row_marks(buf, ns, ids)
      end
      for i = 1, #(handle.mark_ids or {}) do
        pcall(vim.api.nvim_buf_del_extmark, buf, ns, handle.mark_ids[i])
      end
      state.hl_by_row = {}
      state.mark_by_row = {}
    else
      while prefix <= old_n and prefix <= new_n and prev[prefix] == lines[prefix] do
        prefix = prefix + 1
      end
      while old_n - suffix >= prefix and new_n - suffix >= prefix and prev[old_n - suffix] == lines[new_n - suffix] do
        suffix = suffix + 1
      end
      if prefix <= old_n - suffix or prefix <= new_n - suffix then
        lines_changed = true
        local slice = {}
        for i = prefix, new_n - suffix do
          slice[#slice + 1] = lines[i]
        end
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_set_lines(buf, prefix - 1, old_n - suffix, false, slice)
        vim.bo[buf].modifiable = false
      end
    end

    if lines_changed then
      local copy = {}
      for i = 1, new_n do
        copy[i] = lines[i]
      end
      state.lines = copy
    end

    local new_hl_by_row = {}
    for _, h in ipairs(highlights or {}) do
      local row = h.row
      local bucket = new_hl_by_row[row]
      if not bucket then
        bucket = {}
        new_hl_by_row[row] = bucket
      end
      bucket[#bucket + 1] = h
    end

    local mid_start = prefix - 1
    local old_mid_end = old_n - suffix - 1
    local new_mid_end = new_n - suffix - 1
    local delta = new_n - old_n

    if not full_sync and lines_changed then
      for r = mid_start, old_mid_end do
        if state.mark_by_row[r] then
          delete_row_marks(buf, ns, state.mark_by_row[r])
          state.mark_by_row[r] = nil
          marks_changed = true
        end
        state.hl_by_row[r] = nil
      end

      if delta ~= 0 then
        local next_marks, next_hl = {}, {}
        for r, ids in pairs(state.mark_by_row) do
          if r < mid_start then
            next_marks[r] = ids
          elseif r >= old_n - suffix then
            next_marks[r + delta] = ids
          else
            delete_row_marks(buf, ns, ids)
            marks_changed = true
          end
        end
        for r, hl_list in pairs(state.hl_by_row) do
          if r < mid_start then
            next_hl[r] = hl_list
          elseif r >= old_n - suffix then
            next_hl[r + delta] = hl_list
          end
        end
        state.mark_by_row = next_marks
        state.hl_by_row = next_hl
      end
    end

    local dirty_rows = {}
    for r in pairs(state.hl_by_row) do
      dirty_rows[r] = true
    end
    for r in pairs(new_hl_by_row) do
      dirty_rows[r] = true
    end

    for r in pairs(dirty_rows) do
      local next_list = new_hl_by_row[r]
      local force_row = full_sync or (lines_changed and r >= mid_start and r <= new_mid_end)
      if force_row or not same_highlights(state.hl_by_row[r], next_list) then
        marks_changed = true
        if state.mark_by_row[r] then
          delete_row_marks(buf, ns, state.mark_by_row[r])
          state.mark_by_row[r] = nil
        end
        if next_list and #next_list > 0 then
          local ids = {}
          for i = 1, #next_list do
            local h = next_list[i]
            local grp = ensure_hl(h.fill, h.bold)
            if grp then
              local ok, id = pcall(vim.api.nvim_buf_set_extmark, buf, ns, h.row, h.col_start, {
                end_col = h.col_end,
                hl_group = grp,
              })
              if ok and id then ids[#ids + 1] = id end
            end
          end
          state.mark_by_row[r] = #ids > 0 and ids or nil
          state.hl_by_row[r] = next_list
        else
          state.hl_by_row[r] = nil
        end
      end
    end

    if marks_changed then
      local flat = {}
      for _, ids in pairs(state.mark_by_row) do
        for i = 1, #ids do
          flat[#flat + 1] = ids[i]
        end
      end
      handle.mark_ids = flat
    end

    return {
      lines_changed = lines_changed,
      marks_changed = marks_changed,
      full_sync = full_sync,
      start_row = mid_start,
      end_row = new_mid_end,
    }
  end

  return { patch_buffer = patch_buffer }
end
