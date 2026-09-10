-- Hermetic init for the test suite.
-- Deliberately does NOT source the user's Neovim config: tests must not depend on
-- whatever plugins happen to be installed on the machine running them.

local plugin_root = vim.fn.fnamemodify(debug.getinfo(1).source:sub(2), ':p:h:h')
vim.opt.runtimepath:prepend(plugin_root)

-- plenary supplies the busted harness; look wherever the common plugin managers put it
local candidates = {
  vim.fn.stdpath('data') .. '/lazy/plenary.nvim',
  vim.fn.stdpath('data') .. '/site/pack/packer/start/plenary.nvim',
  vim.fn.stdpath('data') .. '/site/pack/vendor/start/plenary.nvim',
  vim.fn.expand('~/.local/share/nvim/lazy/plenary.nvim'),
}

local plenary
for _, path in ipairs(candidates) do
  if vim.fn.isdirectory(path) == 1 then
    plenary = path
    break
  end
end

if not plenary then
  io.stderr:write('plenary.nvim not found; looked in:\n  ' .. table.concat(candidates, '\n  ') .. '\n')
  vim.cmd('cquit 1')
end

vim.opt.runtimepath:prepend(plenary)
vim.cmd('runtime plugin/plenary.vim')
