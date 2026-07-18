-- require("wilder").setup({modes = {':', '/', '?'}})  
-- local wilder = require('wilder')
-- wilder.setup({modes = {':', '/', '?'}})
-- wilder.set_option('renderer', wilder.popupmenu_renderer(
--   wilder.popupmenu_border_theme({
--     highlights = {
--       border = 'Normal', -- highlight to use for the border
--     },
--     border = 'rounded',
--     left = {' ', wilder.popupmenu_devicons()},
--   right = {' ', wilder.popupmenu_scrollbar()},
--   })
-- ))
--
-- vim.g.python3_host_prog = '/usr/bin/python3'


local wilder = require('wilder')
wilder.setup({modes = {':', '/', '?'}})
wilder.set_option('renderer', wilder.popupmenu_renderer(
  wilder.popupmenu_border_theme({
    highlights = {
      border = 'Normal',
    },
    border = 'rounded',
    -- popupmenu_devicons() can trigger Vimscript Funcref errors in some setups;
    -- use a minimal left column instead to avoid E704/Funcref issues.
    left = { ' ' },
    right = { ' ', wilder.popupmenu_scrollbar() },
  })
))
