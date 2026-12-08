return {
    'RRethy/nvim-base16',
    config = function()
        require('base16-colorscheme').setup({
            base00 = "#222329", base01 = "#2b2c33", base02 = "#393a45", base03 = "#7d7f8b",
            base04 = "#aeb0bd", base05 = "#e8e8ee", base06 = "#f1f1f5", base07 = "#fafafd",
            base08 = "#e39aaa", base09 = "#dda58f", base0A = "#e3c77f", base0B = "#9ac8a8",
            base0C = "#88c9ce", base0D = "#9abce3", base0E = "#bba8e3", base0F = "#cd9fbd"
        })
        -- Ensure that Normal background is set to transparent
        vim.cmd("highlight Normal guibg=none")
        vim.cmd [[
            highlight LineNr guibg=NONE ctermbg=NONE
            highlight CursorLineNr guibg=NONE ctermbg=NONE
            highlight SignColumn guibg=NONE ctermbg=NONE
        ]]
    end
}
