return {
    'RRethy/nvim-base16',
    config = function()
        require('base16-colorscheme').setup(require('speyll.palette').base16)
        -- Ensure that Normal background is set to transparent
        vim.cmd("highlight Normal guibg=none")
        vim.cmd [[
            highlight LineNr guibg=NONE ctermbg=NONE
            highlight CursorLineNr guibg=NONE ctermbg=NONE
            highlight SignColumn guibg=NONE ctermbg=NONE
        ]]
    end
}
