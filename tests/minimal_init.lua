local root = vim.fn.getcwd()
local plenary = vim.env.PLENARY_PATH or (vim.fn.stdpath "data" .. "/lazy/plenary.nvim")
vim.opt.rtp:prepend(plenary)
vim.opt.rtp:prepend(root)
vim.opt.swapfile = false
vim.opt.shadafile = "NONE"
vim.opt.loadplugins = false
