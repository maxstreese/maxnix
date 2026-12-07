-- My Neovim configuration, loaded by the generated init.lua
-- (../neovim.nix). Plain Lua against Neovim's own API: everything here is
-- in `:help`, and the plugins come from nixpkgs, so there is no plugin
-- manager and nothing is downloaded at run time.

-- Space as leader, and the picker keys below, are LazyVim's, which this
-- replaced: the fingers already know them.
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

vim.o.number = true
-- Searches ignore case until the pattern contains a capital.
vim.o.ignorecase = true
vim.o.smartcase = true
-- Undo history survives closing the file.
vim.o.undofile = true
-- Yank and paste go through the system clipboard.
vim.o.clipboard = "unnamedplus"

-- ── Colours ─────────────────────────────────────────────────────────────
-- The terminal's sixteen, not a palette of Neovim's own: every colour on
-- screen is then one of ghostty's, which come from the wallpaper through
-- DMS (../../desktop/ghostty.nix), and the editor follows the terminal
-- wherever it runs, a host without DMS or an SSH session included. Set
-- explicitly, because Neovim otherwise switches 24-bit colour on when the
-- terminal can do it. The price is sixteen colours for all of syntax.
vim.o.termguicolors = false

-- Neovim's default scheme, with the groups it leaves uncoloured in this
-- mode given one: comments, keywords, types and constants all came out as
-- plain text. Numbers are palette slots. Comments are not 8, the usual
-- grey: DMS makes that one #434149 on a #141218 background, too dark to
-- read. Selections take 5, which is ghostty's own selection colour.
local hl = function(group, spec)
  vim.api.nvim_set_hl(0, group, spec)
end
hl("Comment", { ctermfg = 4, italic = true })
hl("Statement", { ctermfg = 6, bold = true })
hl("Type", { ctermfg = 3 })
hl("Constant", { ctermfg = 11 })
hl("String", { ctermfg = 2 })
hl("LineNr", { ctermfg = 8 })
hl("CursorLineNr", { ctermfg = 7, bold = true })
hl("Visual", { ctermbg = 5 })
hl("Pmenu", { ctermbg = 8 })
hl("PmenuSel", { ctermbg = 5, bold = true })
hl("NormalFloat", { ctermbg = 0 })

-- ── Leaving insert mode ─────────────────────────────────────────────────
-- `fd` (Spacemacs' key, the one the fingers know) and `jk` (Vim's usual
-- one) are Escape when rolled, through better-escape (../neovim.nix).
require("better_escape").setup({
  -- How soon the second key has to follow. The plugin's default is
  -- timeoutlen, a full second, and `fd` is also a word typed here (the
  -- tool): at 200 ms a deliberate f, d stays text. A first guess, to be
  -- tuned by feel.
  timeout = 200,
  -- Insert mode only. The defaults map jk in visual mode as well, where j
  -- and k are motions and down-then-up would drop the selection, and in
  -- terminal mode, which is what fzf-lua's picker is: a query with "jk"
  -- in it would leave the prompt.
  default_mappings = false,
  mappings = {
    i = {
      f = { d = "<Esc>" },
      j = { k = "<Esc>" },
    },
  },
})

-- ── Highlighting ────────────────────────────────────────────────────────
-- Tree-sitter, for every file type that has a parser; the parsers and
-- queries are installed by ../neovim.nix. pcall, because a file type
-- without one makes start() raise, and those keep Neovim's regex syntax.
vim.api.nvim_create_autocmd("FileType", {
  callback = function(ev)
    pcall(vim.treesitter.start, ev.buf)
  end,
})

-- ── Finding things ──────────────────────────────────────────────────────
-- fzf-lua drives the fzf binary: files through fd, grep through ripgrep,
-- both honouring .gitignore.
local fzf = require("fzf-lua")
fzf.setup({})
vim.keymap.set("n", "<leader><space>", fzf.files, { desc = "Find files" })
vim.keymap.set("n", "<leader>/", fzf.live_grep, { desc = "Grep the project" })
vim.keymap.set("n", "<leader>,", fzf.buffers, { desc = "Open buffers" })
vim.keymap.set("n", "<leader>sr", fzf.resume, { desc = "Resume the last picker" })

-- ── Language servers ────────────────────────────────────────────────────
-- nvim-lspconfig only supplies each server's definition (command, file
-- types, root markers); starting and attaching is Neovim's own vim.lsp.
-- The servers themselves are on nvim's PATH from ../neovim.nix.
--
-- nixd formats by running a formatter; nixfmt is the one this repo's
-- treefmt uses, so a save here and `nix fmt` agree.
vim.lsp.config("nixd", {
  settings = { nixd = { formatting = { command = { "nixfmt" } } } },
})
-- Metals is the only language server Scala has. It formats with scalafmt,
-- and only in a project that carries a .scalafmt.conf.
vim.lsp.enable({ "nixd", "metals" })

-- Neovim shows diagnostics only as signs and underlines by default; this
-- writes the message at the end of the line as well.
vim.diagnostic.config({ virtual_text = true })

-- Completion from the language server, offered while typing. noselect, so
-- Enter stays a newline until an entry is picked with Ctrl-N/Ctrl-P.
vim.o.completeopt = "menuone,noselect,popup"

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local client = assert(vim.lsp.get_client_by_id(ev.data.client_id))
    if client:supports_method("textDocument/completion") then
      vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
    end
    -- Neovim's defaults cover the rest (K hover, grn rename, gra code
    -- action, grr references); go-to-definition is only on Ctrl-], so gd
    -- is added for it.
    vim.keymap.set("n", "gd", vim.lsp.buf.definition, { buffer = ev.buf, desc = "Go to definition" })
  end,
})

-- Format on save, through whichever attached server can format. Synchronous
-- on purpose: the write waits for the formatted text, up to three seconds,
-- after which the file is written as it is.
vim.api.nvim_create_autocmd("BufWritePre", {
  callback = function(ev)
    if #vim.lsp.get_clients({ bufnr = ev.buf, method = "textDocument/formatting" }) > 0 then
      vim.lsp.buf.format({ bufnr = ev.buf, timeout_ms = 3000 })
    end
  end,
})
