local function probe(label, setup, interval)
  vim.cmd('silent! stopinsert')
  vim.cmd('enew!')
  vim.wait(50, function()
    return vim.api.nvim_get_mode().mode == 'n'
  end, 1)

  if setup then setup() end

  local start = vim.uv.hrtime()
  local ran_at
  local timer = vim.uv.new_timer()
  timer:start(50, 0, function()
    vim.schedule(function()
      ran_at = (vim.uv.hrtime() - start) / 1e6
    end)
  end)

  vim.wait(500, function()
    return ran_at ~= nil
  end, interval)

  timer:close()

  local mode = vim.api.nvim_get_mode().mode

  vim.cmd('silent! stopinsert')

  return string.format('%-34s ran=%s mode=%s', label, ran_at and string.format('%.0fms', ran_at) or 'never', mode)
end

describe('wait probe:', function()
  it('reports when scheduled callbacks run inside vim.wait', function()
    local float = function()
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_open_win(buf, true, { relative = 'editor', row = 1, col = 1, width = 20, height = 1 })
    end

    local lines = {
      probe('plain, interval 10', nil, 10),
      probe('startinsert!, interval 10', function()
        vim.cmd('startinsert!')
      end, 10),
      probe('startinsert!, interval 1', function()
        vim.cmd('startinsert!')
      end, 1),
      probe('float + startinsert!, interval 10', function()
        float()
        vim.cmd('startinsert!')
      end, 10),
      probe('float only, interval 10', float, 10),
      probe('startinsert! in schedule, int 10', function()
        vim.schedule(function()
          vim.cmd('startinsert!')
        end)
      end, 10),
    }

    error('\n' .. tostring(vim.version().build) .. ' ' .. tostring(vim.version()) .. '\n' .. table.concat(lines, '\n'))
  end)
end)
