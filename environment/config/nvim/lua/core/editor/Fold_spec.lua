local Fold = require('core.editor.Fold')

describe('Fold:', function()
  describe('lnum and range', function()
    it('reads the fold expression line and the folded range', function()
      vim.api.nvim_set_vvar('foldstart', 2)
      vim.api.nvim_set_vvar('foldend', 4)

      assert.are.same(vim.v.lnum, Fold.lnum())
      assert.are.same({ first = 2, last = 4 }, Fold.range())
    end)
  end)
end)
