-- ================================================================
-- Auxiliary Functions and Values
-- ================================================================

HOME = os.getenv('HOME')
local colorscheme = "kanagawa-wave"

-- Restore cursor position
vim.api.nvim_create_autocmd("VimEnter", {
  callback = function()
    vim.defer_fn(function()
      local ft = vim.bo.filetype
      local ignore = {
        gitcommit = true,
        gitrebase = true,
      }

      if ignore[ft] then return end

      -- Skip if nvim was opened with a +line argument
      for _, arg in ipairs(vim.v.argv) do
        if arg:match("^%+%d+$") then return end
      end

      local mark = vim.api.nvim_buf_get_mark(0, '"')
      local lcount = vim.api.nvim_buf_line_count(0)

      if mark[1] > 0 and mark[1] <= lcount then
        vim.cmd('normal! g`"')         -- move to last position
        vim.cmd('normal! zv')          -- open folds to make cursor visible
      end
    end, 1)
  end,
})

-- Only highlight current window's cursorline
vim.api.nvim_create_autocmd({ "InsertLeave", "WinEnter", "BufEnter" }, {
  callback = function()
    vim.wo.cursorline = true
  end,
})
vim.api.nvim_create_autocmd({ "InsertEnter", "WinLeave", "BufLeave" }, {
  callback = function()
    vim.wo.cursorline = false
  end,
})

-- Save the current neovim file I'm at
-- Used in a tmux hotkey
vim.api.nvim_create_autocmd({"BufEnter", "FocusGained"}, {
  callback = function()
    local file = vim.fn.expand("%:p")
    local last_file_path = vim.fn.expand("$HOME/.nvim_last_file")
    vim.fn.writefile({file}, last_file_path)
  end
})

function _G.toggle_foldmethod()
  local current_foldmethod = vim.wo.foldmethod
  if current_foldmethod == 'indent' then
    vim.opt.foldmethod = 'syntax'
  else
    vim.opt.foldmethod = 'indent'
  end
end

-- Diagnostics: don't recompute on every keystroke, and don't render virtual
-- text while typing. The CursorHold float below + InsertLeave refresh keep
-- diagnostics visible where it matters; the per-keystroke redraw is what
-- causes felt lag on TS/JS files with eslint_d via none-ls.
vim.diagnostic.config({
  virtual_text = { current_line = true },
  update_in_insert = false,
})
-- vim.diagnostic.config() (no namespace) re-shows EVERY cached buffer. In
-- Neovim 0.12.2 a stale buffer left in the diagnostic cache (seen on TS files
-- via none-ls/eslint_d) makes that global re-show crash in once_buf_loaded
-- ("Invalid buffer id"). pcall swallows only that upstream re-render error --
-- the config value is still applied before the loop runs. The scoped
-- show(nil, 0) then re-renders just the current buffer, so its virtual text is
-- restored regardless of where the aborted loop stopped.
vim.api.nvim_create_autocmd("InsertEnter", {
  callback = function()
    pcall(vim.diagnostic.config, { virtual_text = false })
    pcall(vim.diagnostic.show, nil, 0)
  end,
})
vim.api.nvim_create_autocmd("InsertLeave", {
  callback = function()
    pcall(vim.diagnostic.config, { virtual_text = { current_line = true } })
    pcall(vim.diagnostic.show, nil, 0)
  end,
})

vim.api.nvim_create_autocmd("CursorHold", {
  callback = function()
    local opts = {
      focusable = true,
      close_events = { "BufLeave", "CursorMoved", "InsertEnter", "FocusLost" },
      border = "rounded",
      source = "always",
      prefix = "",
    }
    local cursor_pos = vim.api.nvim_win_get_cursor(0)
    local bufnr = vim.api.nvim_get_current_buf()
    local line = cursor_pos[1] - 1
    local col = cursor_pos[2]
    local diagnostics = vim.diagnostic.get(bufnr, { lnum = line })

    -- Only open the float when a diagnostic covers the cursor column
    for _, diagnostic in ipairs(diagnostics) do
      if diagnostic.col <= col and col < (diagnostic.end_col or diagnostic.col + 1) then
        vim.diagnostic.open_float(nil, opts)
        return
      end
    end
  end,
})

-- Mermaid indent: Custom implementation supporting flowchart, sequenceDiagram, and stateDiagram
function _G.MermaidIndent()
  local lnum = vim.v.lnum
  if lnum == 1 then return 0 end

  local block_stack = {}
  for i = 1, lnum - 1 do
    local line = vim.fn.getline(i):match("^%s*(.*)")
    -- Sequence diagram blocks
    if line:match("^alt%s") or line:match("^opt%s") or
       line:match("^loop%s") or line:match("^critical%s") or
       line:match("^par%s") or line:match("^rect%s") or
       line:match("^box%s") or line:match("^break%s") then
      table.insert(block_stack, line)
    -- Flowchart blocks
    elseif line:match("^subgraph%s") then
      table.insert(block_stack, line)
    -- State diagram blocks (using {} syntax)
    elseif line:match("state%s.*{$") then
      table.insert(block_stack, line)
    -- Closing blocks
    elseif (line == "end" or line == "}") and #block_stack > 0 then
      table.remove(block_stack)
    end
  end

  local current = vim.fn.getline(lnum):match("^%s*(.*)")

  -- Diagram type declarations should not be indented
  if current:match("^sequenceDiagram") or current:match("^flowchart") or
     current:match("^stateDiagram") or current:match("^graph%s") then
    return 0
  -- Closing keywords at same level as opening block
  elseif (current == "end" or current == "}") and #block_stack > 0 then
    return (#block_stack - 1) * 2
  -- else/and/option are at same level as their parent block
  elseif (current:match("^else%s") or current:match("^and%s") or
          current:match("^option%s")) and #block_stack > 0 then
    return (#block_stack - 1) * 2
  -- Opening block keywords
  elseif current:match("^alt%s") or current:match("^opt%s") or
         current:match("^loop%s") or current:match("^critical%s") or
         current:match("^par%s") or current:match("^rect%s") or
         current:match("^box%s") or current:match("^break%s") or
         current:match("^subgraph%s") then
    return (#block_stack) * 2
  -- Everything else gets indented based on block depth
  else
    return (#block_stack) * 2
  end
end

vim.api.nvim_create_autocmd("FileType", {
  pattern = { "mermaid", "mmd" },
  callback = function()
    vim.opt_local.indentexpr = "v:lua.MermaidIndent()"
  end,
})

-- ================================================================
-- Core Settings
-- ================================================================

vim.opt.encoding='utf-8'

vim.opt.updatetime = 2000

-- PHP: slower updatetime for better LSP performance
vim.api.nvim_create_autocmd('VimEnter', {
  pattern = '*.php',
  callback = function()
    vim.opt.updatetime = 8000
  end,
})

-- Toggle mouse scroll
vim.opt.mouse = 'a'
-- vim.opt.mouse = ''

-- Improve Performance
vim.opt.ttyfast = true
vim.opt.modelines = 0

-- regexpengine left at default (0 = auto). =1 forces the legacy BT engine,
-- which has catastrophic backtracking on TS/JS/RST syntax patterns; =2 (NFA)
-- is not universally faster either. The 100KB guard below also kills vim regex
-- syntax on big files, so this only mattered on small/medium ones — and there
-- the default's per-pattern choice wins.

vim.opt.synmaxcol = 213
-- syntax sync minlines/maxlines left at defaults: with Treesitter highlight
-- active, vim's legacy syntax-sync rarely runs, so tuning it buys nothing.

vim.opt.timeoutlen = 512
vim.opt.ttimeoutlen = 16

-- Large file guard: disable vim regex syntax for files >100KB.
-- Vim's regex syntax (typescriptcommon.vim) has catastrophic backtracking
-- on complex TS files (vim/vim#18782). Treesitter highlight handles these fine.
vim.api.nvim_create_autocmd("FileType", {
  callback = function(args)
    local max_filesize = 100 * 1024 -- 100 KB
    local ok, stats = pcall(vim.loop.fs_stat, vim.api.nvim_buf_get_name(args.buf))
    if not (ok and stats and stats.size > max_filesize) then
      return
    end

    vim.schedule(function()
      if vim.api.nvim_buf_is_valid(args.buf) then
        vim.bo[args.buf].syntax = ""
      end
    end)
  end,
})

-- Fold options. I prefer fold by indentation

vim.opt.foldmethod = 'indent'
vim.opt.foldlevelstart = 2
vim.opt.foldnestmax = 20 -- This is the max value, hard limited by neovim code
vim.opt.foldenable = true

vim.opt.listchars = {
  nbsp = '˽',
  trail = '˽',
  tab = '\\┆\\',
}
vim.opt.list = true

-- Search options
vim.opt.incsearch = true
vim.opt.smartcase = true
vim.opt.hlsearch = false

-- Split options
vim.opt.splitbelow = true
vim.opt.splitright = true

-- Completion options
vim.opt.wildmode = 'longest,list'
vim.opt.wildmenu = true
vim.opt.completeopt = 'longest,menu'

-- Set vim title automatically
vim.opt.title = true

-- Share clipboard with system
vim.opt.clipboard = 'unnamed,unnamedplus'

-- No annoying backup files
vim.opt.backup = false
vim.opt.writebackup = false
vim.opt.swapfile = false

-- Auto-reload files when changed externally
vim.opt.autoread = true

-- Check for file changes when cursor stops moving or when entering buffer
vim.api.nvim_create_autocmd({ "CursorHold", "CursorHoldI", "FocusGained", "BufEnter" }, {
  callback = function()
    if vim.fn.mode() ~= 'c' then
      vim.cmd('checktime')
    end
  end,
})

-- Notify when file is auto-reloaded
vim.api.nvim_create_autocmd("FileChangedShellPost", {
  callback = function()
    vim.notify("File reloaded: " .. vim.fn.expand("%"), vim.log.levels.INFO)
  end,
})

-- Indentation options
-- smartindent + cindent left OFF globally. Filetype indent plugins (loaded by
-- Neovim's runtime, plus Treesitter where applicable) handle real indentation;
-- enabling cindent globally re-indents on every cinkeys character (`{`, `}`,
-- `:`, `e` in `else`...) even in non-C languages, which is per-keystroke cost
-- with no benefit. smartindent is documented as obsolete when filetype indent
-- is on. Re-enable per filetype if a specific one regresses.
vim.opt.autoindent = true
vim.opt.preserveindent = true
vim.opt.copyindent = true

-- Spaces for indentation
vim.opt.expandtab = true
vim.opt.smarttab = true

-- The size of your indentation
vim.opt.tabstop = 2
vim.opt.shiftwidth = 2
vim.opt.softtabstop = 2
vim.opt.shiftround = true

-- Indentation for HTML
vim.g.html_indent_script1 = 'inc'
vim.g.html_indent_style1 = 'inc'
vim.g.html_indent_inctags = 'html,body,head'


-- Automatically set wrap when starting a vim diff
vim.api.nvim_create_autocmd('FilterWritePre', {
  pattern = '*',
  callback = function()
    if vim.wo.diff then
      vim.opt_local.wrap = true
    end
  end,
})

-- Virtual edit preferences: in block wise
vim.opt.virtualedit = 'block'

-- Colorscheme
vim.opt.background = 'dark'

-- ================================================================
-- Interface
-- ================================================================

-- Don't pass messages to |ins-completion-menu|.
vim.opt.shortmess:append("c")

-- Height of bottom command panel
vim.opt.cmdheight = 1

-- Highlight current line (disable to reduce redraw cost)
vim.opt.cursorline = true

-- Show line numbers (disable to reduce redraw cost)
vim.opt.number = true
-- set relativenumber

vim.opt.wrap = true
vim.opt.whichwrap:append("<,>")
vim.opt.textwidth = 0 -- disable hard wrap; rely on soft wrap above

-- Transparency in some terminals
vim.api.nvim_set_hl(0, "Normal", { ctermbg = "none" })
vim.api.nvim_set_hl(0, "NonText", { ctermbg = "none" })

-- General vision
vim.opt.lbr = true
-- vim.opt.scrolloff = 999  -- Cursor is always in the middle of screen

-- Status Line
vim.opt.ruler = false
vim.opt.laststatus = 2

-- More visible search
vim.api.nvim_set_hl(0, "IncSearch", {
  bg = "red",
  underline = true,
})


-- ================================================================
-- Hotkeys
-- ================================================================

-- Map to <space>
vim.g.mapleader = ' '

-- Toggle foldmethod between "indent" and "syntax"
-- This is useful when dealing with files too nested, where the "indent" becomes limited
-- since neovim has a internal limit of "20" foldnestmax.
-- In those case, switching to "syntax" is the workaround
vim.keymap.set(
  'n',
  '<leader>tf',
  '<Cmd>lua _G.toggle_foldmethod()<CR>',
  { silent = false, desc = "Toggle fold method" }
)

-- Send deleted thing with 'x' and 'c' to black hole
vim.keymap.set('n', 'x', '"_x', { silent = true })
vim.keymap.set('n', 'X', '"_X', { silent = true })
vim.keymap.set('n', 'c', '"_c', { silent = true })
vim.keymap.set('n', 'C', '"_C', { silent = true })

-- Add ; or , in the end of the line
vim.keymap.set('n', ';;', 'mqA;<esc>`q', { silent = true })
vim.keymap.set('n', ',,', 'mqA,<esc>`q', { silent = true })

-- Efficient way to move through your code using the Arrow Keys
vim.keymap.set({ 'n', 'v' }, '<left>', 'h', { silent = true })
vim.keymap.set({ 'n', 'v' }, '<down>', 'gj', { silent = true })
vim.keymap.set({ 'n', 'v' }, '<up>', 'gk', { silent = true })
vim.keymap.set({ 'n', 'v' }, '<right>', 'l', { silent = true })

-- Move to the beginning of the indentation level
vim.keymap.set('', '<S-left>', '^', { silent = true })
vim.keymap.set('', '<home>', '^', { silent = true })

-- Move to the end of a line in a smarter way
vim.keymap.set('', '<S-right>', 'g_', { silent = true })
vim.keymap.set('', '<end>', 'g_', { silent = true })

-- Easier to align
vim.keymap.set('x', '>', '>gv', { silent = true })
vim.keymap.set('x', '<', '<gv', { silent = true })

-- Disable annoying auto-increment number feature
vim.keymap.set('', '<C-a>', '<Nop>', { noremap = false, silent = true })
vim.keymap.set('', 'g<C-a>', '<Nop>', { noremap = false, silent = true })
vim.keymap.set('', '<C-x>', '<Nop>', { noremap = false, silent = true })
vim.keymap.set('', 'g<C-x>', '<Nop>', { noremap = false, silent = true })

-- Toggles the number lines
vim.keymap.set(
  'n',
  '<leader>tn',
  ':set number!<cr>',
  { silent = true, desc = "Toggle line numbers" }
)

-- Search only in visual selection
vim.keymap.set('v', '/', '<esc>/\\%V', { silent = true, desc = "Search on selected block" })

-- PrettyXML: Format a line of XML
vim.keymap.set(
  'v',
  '<leader>Fxml',
  ':!xmllint --format --recover - 2>/dev/null<cr>',
  { silent = true, desc = "Pretty format XML" }
)

-- PrettyPSQL: Format a line of PSQL
vim.keymap.set(
  'v',
  '<leader>Fpsql',
  ':!pg_format -f 0 -s 2 -u 0<cr>',
  { silent = true, desc = "Pretty format SQL" }
)

-- Selected last pasted text
vim.keymap.set('n', 'gp', "V']", { silent = true })

-- Autoformat pasted text.
-- Keep the cursor in the best place.
vim.keymap.set({ 'n', 'v' }, 'p', function()
  local win = 0
  local pos = vim.api.nvim_win_get_cursor(win)
  local originalConfig = vim.o.lazyredraw
  local count = vim.v.count
  vim.o.lazyredraw = true

  if vim.fn.mode() == 'v' or vim.fn.mode() == 'V' then
    -- Visual paste and reindent
    if count > 1 then
      vim.cmd('normal! ' .. count .. 'p')
    else
      vim.cmd('normal! p')
    end
    vim.cmd('normal! gv=gv')    -- reselect and reindent
  else
    -- Normal paste and reindent
    if count > 1 then
      vim.cmd('normal! ' .. count .. "p=']")
    else
      vim.cmd("normal! p=']")
    end
  end

  -- Restore original cursor position
  vim.api.nvim_win_set_cursor(win, pos)
  vim.o.lazyredraw = originalConfig
end, { silent = true, expr = false })

vim.keymap.set('n', 'P', function()
  local count = vim.v.count
  return (count > 1 and (count .. "P=']") or "P=']")
end, { silent = true, expr = true })

-- Keep cursor position after yanking on visual selections
-- Has an optimization to avoid 2 vim redraws, which cause a flicker
vim.keymap.set('v', 'y', function()
  local win = 0
  local pos = vim.api.nvim_win_get_cursor(win)
  local originalConfig = vim.o.lazyredraw
  vim.o.lazyredraw = true

  vim.cmd('normal! y')

  vim.api.nvim_win_set_cursor(win, pos)
  vim.o.lazyredraw = originalConfig
end, { silent = true })

-- Keep cursor position after reindenting visually selected text
vim.keymap.set('v', '=', function()
  local win = 0
  local pos = vim.api.nvim_win_get_cursor(win)
  local originalConfig = vim.o.lazyredraw
  vim.o.lazyredraw = true

  vim.cmd('normal! =')   -- reindent selected region

  vim.api.nvim_win_set_cursor(win, pos)
  vim.o.lazyredraw = originalConfig
end, { silent = true })

-- Cross-OS file opener for the preview keymaps below.
-- A `:!` shell is non-interactive, so the user's `open` alias isn't loaded; call the real binary.
local preview_open = vim.fn.has('mac') == 1 and 'open' or 'xdg-open'

-- Preview for HTML
vim.keymap.set(
  'n',
  '<leader>vh',
  ':!' .. preview_open .. ' % &<cr>',
  { noremap = false, silent = true, desc = "Preview HTML file" }
)

-- Preview for OpenAPI
vim.keymap.set(
  'n',
  '<leader>vo',
  ':!rm -fr /tmp/brunogsa-vim-openapi-preview.html && npx redocly build-docs % --output /tmp/brunogsa-vim-openapi-preview.html && ' .. preview_open .. ' /tmp/brunogsa-vim-openapi-preview.html &<cr>',
  { noremap = false, silent = true, desc = "Preview OpenAPI spec" }
)

-- Preview for AsyncAPI
vim.keymap.set(
  'n',
  '<leader>va',
  ':!rm -fr /tmp/brunogsa-vim-asyncapi-preview && ag % @asyncapi/html-template -o /tmp/brunogsa-vim-asyncapi-preview && ' .. preview_open .. ' /tmp/brunogsa-vim-asyncapi-preview/index.html &<cr>',
  { noremap = false, silent = true, desc = "Preview AsyncAPI spec" }
)

-- Preview for Markdown (render current buffer to a single-file HTML in /tmp, then open)
vim.keymap.set('n', '<leader>vM', function()
  vim.cmd('write')
  local src = vim.fn.expand('%:p')
  if not src:match('%.md$') then
    vim.notify('md-to-html: current buffer is not a .md file', vim.log.levels.WARN)
    return
  end
  local out = '/tmp/' .. vim.fn.expand('%:t:r') .. '.html'
  local res = vim.fn.system({ vim.fn.expand('~/.local/bin/md-to-html'), src, out })
  if vim.v.shell_error ~= 0 then
    vim.notify('md-to-html failed:\n' .. res, vim.log.levels.ERROR)
    return
  end
  vim.fn.jobstart({ preview_open, out }, { detach = true })
  vim.notify('md-to-html -> ' .. out)
end, { noremap = true, silent = true, desc = "Preview Markdown as single-file HTML" })

local function jump_to_parent_indent()
  -- record current position for jumplist (<C-o> return)
  vim.cmd("normal! m'")

  local curr_lnum = vim.fn.line('.')
  local curr_indent = vim.fn.indent('.')
  for l = curr_lnum - 1, 1, -1 do
    local indd = vim.fn.indent(l)
    if indd < curr_indent and vim.fn.getline(l):match("%S") then
      local col = vim.fn.match(vim.fn.getline(l), "\\S")
      vim.api.nvim_win_set_cursor(0, { l, col })
      vim.cmd('normal! zv')
      vim.cmd('normal! zz')
      return
    end
  end
  -- fallback to first non-blank of file
  local firstcol = vim.fn.match(vim.fn.getline(1), "\\S")
  vim.api.nvim_win_set_cursor(0, { 1, firstcol })
  vim.cmd('normal! zv')
  vim.cmd('normal! zz')
end
vim.keymap.set(
  { "n", "v" },
  "<C-p>",
  jump_to_parent_indent,
  { desc = "Jump to parent indent, open fold, center" }
)

local function jump_to_block_end()
  -- record current position for jumplist (<C-o> return)
  vim.cmd("normal! m'")

  local curr_lnum = vim.fn.line('.')
  local curr_indent = vim.fn.indent('.')
  local last_lnum = vim.fn.line('$')
  local target = curr_lnum

  for l = curr_lnum + 1, last_lnum do
    local text = vim.fn.getline(l)
    if text:match("%S") then
      local indd = vim.fn.indent(l)
      if indd < curr_indent then
        break
      else
        target = l
      end
    else
      -- Blank line: skip it. Blanks don't end the block,
      -- and not advancing target keeps us off a blank line.
    end
  end

  local line_text = vim.fn.getline(target)
  local col = vim.fn.match(line_text, "\\S")
  vim.api.nvim_win_set_cursor(0, { target, col })

  vim.cmd('normal! zv')
  vim.cmd('normal! zz')
end

vim.keymap.set(
  { "n", "v" },
  "<C-e>",
  jump_to_block_end,
  { desc = "Jump to end of indent block, open fold, center" }
)

-- AI Yank
vim.keymap.set("n", "<leader>ay", function()
  local absolute_path = vim.fn.expand("%:p")
  local git_root = vim.fn.systemlist("git rev-parse --show-toplevel")[1]

  if not git_root or git_root == "" then
    vim.notify("Not inside a git repository", vim.log.levels.ERROR)
    return
  end

  -- Use Python for reliable path relativization (works across OSes)
  local relpath_cmd = string.format(
    [[python3 -c "import os; print(os.path.relpath('%s', '%s'))"]],
    absolute_path, git_root
  )
  local relative_path = vim.fn.systemlist(relpath_cmd)[1]

  if not relative_path or relative_path == "" then
    vim.notify("Failed to compute relative path", vim.log.levels.ERROR)
    return
  end

  vim.fn.setreg("+", relative_path)
  vim.notify("Copied: " .. relative_path)
end, { desc = "AI Yank: Copy path from git root", silent = true })

vim.keymap.set("v", "<leader>ay", function()
  local absolute_path = vim.fn.expand("%:p")
  local git_root = vim.fn.systemlist("git rev-parse --show-toplevel")[1]

  if not git_root or git_root == "" then
    vim.notify("Not inside a git repository", vim.log.levels.ERROR)
    return
  end

  local relpath_cmd = string.format(
    [[python3 -c "import os; print(os.path.relpath('%s', '%s'))"]],
    absolute_path, git_root
  )
  local relative_path = vim.fn.systemlist(relpath_cmd)[1]

  if not relative_path or relative_path == "" then
    vim.notify("Failed to compute relative path", vim.log.levels.ERROR)
    return
  end

  -- Exit visual mode so the '< and '> marks are set.
  -- Then read them.
  vim.cmd('normal! \x1b')
  local start_line = vim.fn.line("'<")
  local end_line = vim.fn.line("'>")
  local result = relative_path .. ":" .. start_line .. "-" .. end_line

  vim.fn.setreg("+", result)
  vim.notify("Copied: " .. result, vim.log.levels.INFO)
end, { desc = "AI Yank: Copy path:lines from git root", silent = true })

-- AI Context Append (normal mode: entire file)
vim.keymap.set("n", "<leader>aa", function()
  local context_file = vim.fn.expand("~/.ai-context.txt")

  local content = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  if content == "" then
    vim.notify("Buffer is empty", vim.log.levels.ERROR)
    return
  end

  local file = io.open(context_file, "a")
  if not file then
    vim.notify("Failed to open context file: " .. context_file, vim.log.levels.ERROR)
    return
  end

  if vim.fn.getfsize(context_file) > 0 then
    file:write("\n\n")
  end

  file:write("// " .. vim.fn.expand("%") .. "\n")
  file:write(content)
  file:close()

  vim.notify("File appended to " .. context_file, vim.log.levels.INFO)
end, { desc = "AI Context Append: Append entire file to context file", silent = true })

-- AI Context Append (visual mode: selected text)
vim.keymap.set("v", "<leader>aa", function()
  vim.cmd('normal! "zy')
  local selected_text = vim.fn.getreg('z')

  if not selected_text or selected_text == "" then
    vim.notify("No text selected", vim.log.levels.ERROR)
    return
  end

  local context_file = vim.fn.expand("~/.ai-context.txt")

  local file = io.open(context_file, "a")
  if not file then
    vim.notify("Failed to open context file: " .. context_file, vim.log.levels.ERROR)
    return
  end

  local file_size = vim.fn.getfsize(context_file)
  if file_size > 0 then
    file:write("\n\n")
  end

  file:write("// " .. vim.fn.expand("%") .. "\n")
  file:write(selected_text)
  file:close()

  vim.notify("Text appended to " .. context_file, vim.log.levels.INFO)
end, { desc = "AI Grab Append: Append selected text to global context file", silent = true })

-- ================================================================
-- Plugins
-- ================================================================

-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- Setup lazy.nvim
require("lazy").setup({
  checker = {
    enabled = true,       -- automatically check for plugin updates
    frequency = 7 * 24 * 60 * 60, -- check every week
    notify = true,        -- notify when new updates are found
  },
  -- colorscheme that will be used when installing plugins.
  install = { colorscheme = { colorscheme } },

  spec = {

    -- ================================
    -- Core / Essentials
    -- ================================

    -- Tmux focus event support
    {
      "tmux-plugins/vim-tmux-focus-events",
      event = "VeryLazy",
    },

    -- Handle large files efficiently
    {
      "vim-scripts/LargeFile",
      event = "BufReadPre",
    },

    -- Auto detect indentation (2, 4 spaces, or tabs)
    { "tpope/vim-sleuth" },

    -- Make f/F/t/T hotkeys work across lines
    {
      "rhysd/clever-f.vim",
      init = function()
        -- Recommended defaults
        vim.g.clever_f_across_no_line = 0
      end,
    },

    -- Helper to remember hotkeys
    {
      "folke/which-key.nvim",
      event = "VeryLazy",
      init = function()
        -- Ensure which-key triggers work as expected
        vim.o.timeout = true
        vim.o.timeoutlen = 300
      end,
      config = function()
        local wk = require("which-key")
        wk.setup({
          plugins = {
            spelling = { enabled = true },
          },
          win = {
            border = "rounded",
          },
        })
      end,
    },

    -- Allow easily toggling quickfix and location lists
    {
      "Valloric/ListToggle",
      init = function()
        vim.g.lt_location_list_toggle_map = "<leader>tl"
        vim.g.lt_quickfix_list_toggle_map = "<leader>tq"
      end,
      cmd = { "LTLocationListToggle", "LTQuickfixListToggle" }, -- optional for lazy loading
    },

    -- Easier marks
    {
      "2KAbhishek/markit.nvim",
      dependencies = { "2KAbhishek/pickme.nvim" },
      config = function()
        require("markit").setup({
          -- any options if needed
        })
        -- Set in config (post-setup) so require("markit") is loaded
        vim.keymap.set("n", "<leader>md", require("markit").delete_line, { desc = "Delete marks on this line" })
        vim.keymap.set("n", "<leader>M",  require("markit").delete_buf,  { desc = "Delete all marks in buffer" })
        vim.keymap.set("n", "<leader>mt", require("markit").toggle,      { desc = "Toggle mark at this line" })
        vim.keymap.set("n", "]m",         require("markit").next,        { desc = "Next mark in buffer" })
        vim.keymap.set("n", "[m",         require("markit").prev,        { desc = "Prev mark in buffer" })
      end,
    },

    {
      "szw/vim-maximizer",
      cmd = "MaximizerToggle",
      init = function()
        vim.g.maximizer_set_default_mapping = 0

        vim.keymap.set('n', '<leader><F3>', ':MaximizerToggle<CR>', { silent = true, desc = ":MaximizerToggle" })
        vim.keymap.set('n', '<C-w>z', ':MaximizerToggle<CR>', { silent = true, desc = ":MaximizerToggle" })
      end,
    },

    -- Better paste behavior
    { "conradirwin/vim-bracketed-paste" },

    -- Smooth scrolling.
    -- Avoids losing your place while moving.
    {
      "karb94/neoscroll.nvim",
      event = "VeryLazy",
      config = function()
        require("neoscroll").setup({
          mappings = { '<C-u>', '<C-d>', '<C-b>', '<C-f>', 'zz', 'zt', 'zb' },
          hide_cursor = true,
          stop_eof = true,
          respect_scrolloff = true,
          cursor_scrolls_alone = true,
        })
      end,
    },

    -- Tree-sitter parser manager. Requires the tree-sitter CLI in PATH.
    -- TS-based indent is unsupported.
    -- Built-in filetype indent handles it.
    {
      "romus204/tree-sitter-manager.nvim",
      lazy = false,
      config = function()
        require("tree-sitter-manager").setup({
          ensure_installed = {
            "lua", "vim", "vimdoc",
            "javascript", "typescript", "tsx",
            "html", "css", "json",
            "xml", "yaml", "markdown", "markdown_inline",
            "python", "go", "bash",
            "dockerfile", "terraform",
            "csv", "sql",
          },
          highlight = true,
          auto_install = false,
        })
      end,
    },

    -- Icons (required by many plugins)
    {
      "nvim-tree/nvim-web-devicons",
      lazy = false,
    },

    -- Colorschemes
    {
      "sainnhe/sonokai",
      priority = 1000, -- load early so it's applied before other plugins
      lazy = false,
      init = function()
        vim.g.sonokai_style = "espresso"                   -- Options: default, atlantis, andromeda, shusia, maia, espresso
        vim.g.sonokai_better_performance = 1
        vim.g.sonokai_transparent_background = 1
      end,
    },
    {
      "rebelot/kanagawa.nvim",
      priority = 1000, -- load early so it's applied before other plugins
      lazy = false,
      config = function()
        -- Default options:
        require('kanagawa').setup({
          compile = false,             -- enable compiling the colorscheme
          undercurl = true,            -- enable undercurls
          commentStyle = { italic = true },
          functionStyle = {},
          keywordStyle = { italic = true},
          statementStyle = { bold = true },
          typeStyle = {},
          transparent = true,         -- do not set background color
          dimInactive = false,         -- dim inactive window `:h hl-NormalNC`
          terminalColors = false,       -- define vim.g.terminal_color_{0,17}
          colors = {                   -- add/modify theme and palette colors
            palette = {},
            theme = { wave = {}, lotus = {}, dragon = {}, all = {} },
          },
          overrides = function(_) -- add/modify highlights
            return {}
          end,
          theme = "wave",              -- Load "wave" theme
          background = {               -- map the value of 'background' option to a theme
            dark = "wave",           -- try "dragon" !
            light = "lotus"
          },
        })
      end,
    },

    -- Indentation guides
    {
      "lukas-reineke/indent-blankline.nvim",
      config = function()
        require("ibl").setup({
          indent = { char = "┆" },
          scope = { enabled = true, show_start = true, show_end = true },
        })
      end,
    },

    {
      "nvim-lualine/lualine.nvim",
      config = function()
        require("lualine").setup({
          options = {
            theme = "auto",
            icons_enabled = false,
            section_separators = "",
            component_separators = "|",
            disabled_filetypes = {},
          },
          sections = {
            lualine_a = { "mode" },
            lualine_b = {},
            lualine_c = { { "filename", path = 2 } }, -- full path
            lualine_x = { "filetype" },
            lualine_y = { "progress" },
            lualine_z = { "location" },
          },
          inactive_sections = {
            lualine_a = {},
            lualine_b = {},
            lualine_c = { { "filename", path = 2 } },
            lualine_x = { "location" },
            lualine_y = {},
            lualine_z = {},
          },
        })
      end,
    },

    -- Highlight current word under cursor
    {
      "RRethy/vim-illuminate",
      event = "VeryLazy",
      config = function()
        vim.api.nvim_set_hl(0, "illuminatedWord",     { underline = true })
        vim.api.nvim_set_hl(0, "illuminatedCurWord",  { underline = true })
        vim.api.nvim_set_hl(0, "illuminatedWordText", { underline = true })

        -- Skip insert/visual modes (per-cursor-move highlight is what costs;
        -- underline-while-typing has no value). Drop the "lsp" provider:
        -- documentHighlight is a network round-trip per CursorMoved;
        -- treesitter does the same job locally for identifier matching.
        -- min_count_to_highlight=2 skips highlight when the cursor word has
        -- no other occurrences (no useful signal anyway).
        require("illuminate").configure({
          providers = { "treesitter", "regex" },
          delay = 200,
          modes_denylist = { "i", "v", "V", "\22" }, -- \22 = <C-v>
          large_file_cutoff = 2000,
          min_count_to_highlight = 2,
        })
      end,
    },

    -- Better CSV visualization
    {
      "mechatroner/rainbow_csv",
      ft = "csv",
      init = function()
        vim.g.disable_rainbow_key_mappings = 0
      end,
    },

    -- Highlight interesting words for debug/focus
    {
      "lfv89/vim-interestingwords",
      init = function()
        vim.keymap.set(
          "n",
          "<leader>h",
          ':call InterestingWords("n")<cr>',
          { silent = true, desc = "Highlight word" }
        )

        vim.keymap.set(
          "v",
          "<leader>h",
          ':call InterestingWords("v")<cr>',
          { silent = true, desc = "Highlight selected text" }
        )

        vim.keymap.set(
          "n",
          "<leader>H",
          ":call UncolorAllWords()<cr>",
          { silent = true, desc = ":call UncolorAllWords" }
        )

        vim.g.interestingWordsTermColors = {
          '1', '8', '15', '22', '29', '36', '43', '50', '57', '64',
          '71', '78', '85', '92', '99', '106', '113', '120', '127', '134',
          '141', '148', '155', '162', '169', '176', '183', '190', '197', '204',
          '211', '218'
        }

        vim.g.interestingWordsGUIColors = {
          "#e06c75", "#61afef", "#98c379", "#c678dd",
          "#e5c07b", "#56b6c2", "#d19a66", "#abb2bf",
          "#be5046", "#7ec7a2", "#d387c7", "#a3be8c",
          "#b48ead", "#88c0d0", "#f0a25e", "#5e81ac",
        }
      end,
    },

    -- Better repeaters via .
    { "tpope/vim-repeat", event = "VeryLazy" },

    -- Toggle support for comments on different languages
    {
      "numToStr/Comment.nvim",
      config = function()
        require("Comment").setup()
        local api = require('Comment.api')

        vim.keymap.set('n', '<leader><leader>', function()
          api.toggle.linewise.current()
        end, { desc = "Toggle line comment" })

        vim.keymap.set(
          'x',
          '<leader><leader>',
          "<esc><cmd>lua require('Comment.api').toggle.linewise(vim.fn.visualmode())<CR>",
          { desc = "Toggle visual comment" }
        )
      end,
    },

    -- Text objects
    { "kana/vim-textobj-user" }, -- dependency for others

    -- selects a section of word
    -- pressing: div
    -- produces: produ|ctOwner -> |Owner
    {
      "Julian/vim-textobj-variable-segment",
      dependencies = { "kana/vim-textobj-user" },
    },

    -- selects the next block available
    -- pressing: dib
    -- produces: "use|r" -> ""
    -- produces: 'use|r' -> ''
    -- produces: ( use|r ) -> ()
    -- etc
    {
      "rhysd/vim-textobj-anyblock",
      dependencies = { "kana/vim-textobj-user" },
    },

    -- Auto Closes

    -- Auto-pairs brackets, quotes, etc
    -- Integrates with Treesitter for smarter pairing
    {
      "windwp/nvim-autopairs",
      event = "InsertEnter",
      config = function()
        require("nvim-autopairs").setup({
          check_ts = true, -- Treesitter integration
        })

        -- Integrate with nvim-cmp
        local cmp_autopairs = require("nvim-autopairs.completion.cmp")
        local cmp = require("cmp")
        cmp.event:on(
          "confirm_done",
          cmp_autopairs.on_confirm_done()
        )
      end,
    },

    -- Quickly add/change/delete surrounding characters:
    -- quotes, parentheses, tags, etc
    {
      "kylechui/nvim-surround",
      config = function()
        require("nvim-surround").setup()
      end,
    },

    -- Auto-closes HTML/XML tags, using Treesitter
    {
      "windwp/nvim-ts-autotag",
      ft = {
        "html",
        "xhtml",
        "xml",
        "php",
        "javascript",
        "typescriptreact",
        "javascriptreact",
      },
      event = "InsertEnter",
      opts = {},
    },

    -- Auto-completes block-ending keywords:
    -- like end in Lua/Ruby
    {
      "tpope/vim-endwise",
      ft = {
        "lua",
        "ruby",
        "elixir",
        "sh",
        "bash",
        "zsh",
      },
      event = "InsertEnter",
    },

    -- Project / Folder tree
    {
      "nvim-tree/nvim-tree.lua",
      config = function()
        require("nvim-tree").setup({
          -- example setup, tweak to your preference
          view = {
            width = 30,
            side = "left",
          },
          renderer = {
            icons = {
              show = {
                file = false,
                folder = false,
                folder_arrow = false,
                git = false,
              },
            },
          },
          filters = {
            dotfiles = false,
          },
        })
        vim.keymap.set("n", "<leader>tp", ":NvimTreeToggle<CR>", { desc = ":NvimTreeToggle" })
      end,
    },

    -- Provide context to code being read
    {
      "wellle/context.vim",
      init = function()
        vim.g.context_add_mappings = 0
        vim.g.context_add_autocmds = 0
        vim.g.context_filetype_blacklist = { "nerdtree" }

        -- Disabled by default for performance on large files.
        -- Toggle on with <leader>tc when needed.
        vim.g.context_enabled = 0
        vim.api.nvim_create_autocmd({ "CursorHold", "BufWritePost" }, {
          callback = function()
            if vim.g.context_enabled == 1 then
              vim.cmd("ContextUpdate")
            end
          end,
        })

        vim.keymap.set(
          "n",
          "<leader>tc",
          function()
            vim.cmd("ContextToggle")
          end,
          { silent = true, desc = "Toggle Context plugin" }
        )
      end,
    },

    -- Symbols outline
    {
      "stevearc/aerial.nvim",
      config = function()
        require("aerial").setup({
          backends = { "lsp", "treesitter", "markdown" }, -- in order of priority
          layout = {
            min_width = 25,
            max_width = 40,
            default_direction = "prefer_right",
          },
          show_guides = true,
          highlight_on_hover = true,
        })

        -- Keymap to toggle the aerial sidebar (symbols)
        vim.keymap.set("n", "<leader>ts", ":AerialToggle!<CR>", { silent = true, desc = "Toggle Symbols outline" })
      end,
    },

    -- TreeSJ for join/split blocks
    {
      "Wansmer/treesj",
      keys = {
        { "<leader>lt", ":TSJToggle<CR>", desc = "Toggle Split/Join format" },
      },
      cmd = { "TSJToggle", "TSJSplit", "TSJJoin" },
      config = function()
        require("treesj").setup({
          use_default_keymaps = false,
          check_syntax_error = true,
          max_join_length = 2048,
          cursor_behavior = "hold",
          notify = true,
          dot_repeat = true,
        })
      end,
    },

    -- Multi-cursor
    {
      "mg979/vim-visual-multi",
      init = function()
        vim.g.VM_default_mappings = 0
        vim.g.VM_mouse_mappings = 0
        vim.g.VM_silent_exit = 1
        vim.g.VM_show_warnings = 0
      end,
      keys = {
        { "<C-n>", desc = "Multi Cursor: add cursor" },
        { "<C-x>", desc = "Multi Cursor: skip match" },
      },
    },

    -- Tabular alignment
    {
      "echasnovski/mini.nvim",
      version = false,   -- track HEAD
      event   = "VeryLazy",
      config  = function()
        -- Mini-Align defaults: hit ga, type delimiter, <Enter>
        require("mini.align").setup({
          -- example preset: align “key = value” on the = with one space padding
          mappings = {
            start = "ga",          -- normal/visual
          },
        })
      end,
    },

    -- ================================
    -- Search
    -- ================================

    -- Search by using *
    {
      "nelstrom/vim-visual-star-search",
      keys = { "*", "#", "g*", "g#" },
    },

    -- Better search indexes shown
    {
      "kevinhwang91/nvim-hlslens",
      keys = { "n", "N", "*", "#", "g*", "g#" },
      config = function()
        vim.keymap.set(
          "n",
          "n",
          [[<Cmd>execute('normal! ' . v:count1 . 'n')<CR><Cmd>lua require('hlslens').start()<CR>]],
          { silent = true }
        )

        vim.keymap.set(
          "n",
          "N",
          [[<Cmd>execute('normal! ' . v:count1 . 'N')<CR><Cmd>lua require('hlslens').start()<CR>]],
          { silent = true }
        )

        vim.keymap.set(
          "n",
          "*",
          [[*<Cmd>lua require('hlslens').start()<CR>]],
          { silent = true }
        )

        vim.keymap.set(
          "n",
          "#",
          [[#<Cmd>lua require('hlslens').start()<CR>]],
          { silent = true }
        )

        vim.keymap.set(
          "n",
          "g*",
          [[g*<Cmd>lua require('hlslens').start()<CR>]],
          { silent = true }
        )

        vim.keymap.set(
          "n",
          "g#",
          [[g#<Cmd>lua require('hlslens').start()<CR>]],
          { silent = true }
        )
      end,
    },

    -- Fuzzy search
    { "nvim-lua/plenary.nvim" }, -- dependency

    {
      "nvim-telescope/telescope-fzf-native.nvim",
      build = "make",
      config = function()
        require("telescope").load_extension("fzf")
      end,
    },

    {
      "nvim-telescope/telescope.nvim",
      dependencies = { "nvim-lua/plenary.nvim" },
      keys = {
        { "gf", mode = { "n", "v" }, desc = "Fuzzy search for word/selection" },
        { "gs", mode = { "n", "v" }, desc = "Exact search for word/selection" },
      },
      config = function()
        local telescope = require("telescope")

        telescope.setup({
          defaults = {
            color_devicons = false,

            -- Use relative paths
            path_display = { "relative" },

            -- Layout: use 95% of window width and height
            layout_config = {
              width = 0.95,
              height = 0.95,
              preview_cutoff = 1,
            },

            -- Remove icons
            prompt_prefix = " ",
            selection_caret = " ",
            entry_prefix = " ",
            multi_icon = " ",

            -- Disable folds in preview for performance
            preview = {
              win_config = {
                winhl = "Normal:Normal",
              },
            },
          },
        })

        -- Save and restore fold settings around Telescope invocation
        local function telescope_no_folds_search(search_fn, opts)
          -- Save current fold settings
          local foldenable = vim.wo.foldenable
          local foldmethod = vim.wo.foldmethod
          local foldlevel = vim.wo.foldlevel

          -- Disable folds for maximum performance
          vim.wo.foldenable = false

          search_fn(opts)

          -- Restore fold settings after closing Telescope
          vim.api.nvim_create_autocmd("WinLeave", {
            once = true,
            callback = function()
              vim.wo.foldenable = foldenable
              vim.wo.foldmethod = foldmethod
              vim.wo.foldlevel = foldlevel
            end,
          })
        end

        -- Fuzzy search (fuzzy matching)
        vim.keymap.set("n", "gf", function()
          local word = vim.fn.expand("<cword>")
          telescope_no_folds_search(require("telescope.builtin").live_grep, {
            default_text = word,
          })
        end, { desc = "Fuzzy search for word under cursor (folds disabled)" })

        vim.keymap.set("v", "gf", function()
          local text = vim.fn.getreg("v")
          telescope_no_folds_search(require("telescope.builtin").live_grep, {
            default_text = text,
          })
        end, { desc = "Fuzzy search for selected text (folds disabled)" })

        -- Exact search (literal)
        vim.keymap.set("n", "gs", function()
          local word = vim.fn.expand("<cword>")
          telescope_no_folds_search(require("telescope.builtin").live_grep, {
            default_text = word,
            additional_args = { "--fixed-strings" },
          })
        end, { desc = "Exact search for word under cursor (folds disabled)" })

        vim.keymap.set("v", "gs", function()
          local text = vim.fn.getreg("v")
          telescope_no_folds_search(require("telescope.builtin").live_grep, {
            default_text = text,
            additional_args = { "--fixed-strings" },
          })
        end, { desc = "Exact search for selected text (folds disabled)" })
      end,
    },

    -- ================================
    -- Diff
    -- ================================

    -- Improves vim-diff
    { "chrisbra/vim-diff-enhanced" },

    -- On diff, shows it at character level
    { "rickhowe/diffchar.vim" },

    -- Allow comparing 2 pieces of text in the buffer
    {
      "AndrewRadev/linediff.vim",
      cmd = { "Linediff", "LinediffReset" },
      init = function()
        vim.keymap.set("v", "<leader>d", ":Linediff<cr>", { silent = true, desc = ":Linediff" })
        vim.keymap.set("n", "<leader>D", ":LinediffReset<cr>", { silent = true, desc = ":LinediffReset" })
      end,
    },

    -- ================================
    -- Git
    -- ================================

    -- Git gutter signs, hunk navigation, hunk reset
    {
      "lewis6991/gitsigns.nvim",
      event = { "BufReadPre", "BufNewFile" },
      config = function()
        require("gitsigns").setup({
          signs = {
            add          = { text = "+" },
            change       = { text = "~" },
            delete       = { text = "-" },
            topdelete    = { text = "-" },
            changedelete = { text = "~" },
          },
          numhl = true, -- highlight line numbers for changed lines
        })

        local gs = require("gitsigns")

        -- Hunk navigation
        vim.keymap.set("n", "]h", function() gs.nav_hunk("next") end, { desc = "Next Git hunk" })
        vim.keymap.set("n", "[h", function() gs.nav_hunk("prev") end, { desc = "Previous Git hunk" })

        -- Reset hunk / buffer (discards unstaged changes).
        -- Native `u` undoes the reset.
        vim.keymap.set("n", "<leader>gr", gs.reset_hunk, { desc = "Reset Git hunk" })
        vim.keymap.set("v", "<leader>gr", function()
          gs.reset_hunk({ vim.fn.line("."), vim.fn.line("v") })
        end, { desc = "Reset Git hunk (visual range)" })
        vim.keymap.set("n", "<leader>gR", gs.reset_buffer, { desc = "Reset Git buffer" })

        -- Stage hunk / buffer
        vim.keymap.set("n", "<leader>gs", gs.stage_hunk, { desc = "Stage Git hunk" })
        vim.keymap.set("v", "<leader>gs", function()
          gs.stage_hunk({ vim.fn.line("."), vim.fn.line("v") })
        end, { desc = "Stage Git hunk (visual range)" })
        vim.keymap.set("n", "<leader>gS", gs.stage_buffer, { desc = "Stage Git buffer" })
      end,
    },

    -- Good git diff preview on neovim
    {
      "sindrets/diffview.nvim",
      lazy = false, -- disable lazy-loading so bash vimreview works
      config = function()
        require("diffview").setup({
          use_icons = false,
        })

        -- Automatically refresh diffview on focus regain
        vim.api.nvim_create_autocmd("FocusGained", {
          callback = function()
            local view = require("diffview.lib").get_current_view()
            if view then
              vim.cmd("DiffviewRefresh")
            end
          end,
        })

        -- Auto disable context plugin in diffview buffers
        vim.api.nvim_create_autocmd("FileType", {
          pattern = "DiffviewFiles,DiffviewFileHistory",
          callback = function()
            vim.cmd("ContextDisable")
          end,
        })
        vim.api.nvim_create_autocmd("BufEnter", {
          callback = function()
            local bufname = vim.api.nvim_buf_get_name(0)
            if bufname:match("DiffviewFilePanel") or
               bufname:match("DiffviewFiles") or
               bufname:match("DiffviewFileHistory") then
              vim.cmd("ContextDisable")
            end
          end,
        })

        -- Diffview toggle helpers
        local function close_diffview_and_restore_cursor()
          local current_file = vim.fn.expand("%:p")
          local cursor_line = vim.fn.line(".")
          vim.cmd("DiffviewClose")
          if current_file ~= "" and vim.fn.filereadable(current_file) == 1 then
            vim.cmd("edit " .. vim.fn.fnameescape(current_file))
            vim.api.nvim_win_set_cursor(0, { cursor_line, 0 })
            vim.cmd("normal! zz")
          end
        end

        -- Detect base ref: origin's default branch as its
        -- remote-tracking ref (origin/main), then local main,
        -- then local master.
        --
        -- Why origin/main: local main often lags it, so a
        -- main..HEAD range also carries upstream commits the
        -- branch never made.
        --
        -- Why the fallbacks: "vs base" workflows need a target
        -- even when origin/HEAD is missing (fresh init, partial
        -- clone) or dangling (its remote branch pruned).
        local function get_base_branch()
          local origin_head = vim.fn.systemlist(
            "git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null"
          )
          if vim.v.shell_error == 0 and #origin_head > 0 and origin_head[1] ~= "" then
            vim.fn.system(
              "git rev-parse --verify --quiet "
                .. vim.fn.shellescape(origin_head[1] .. "^{commit}")
                .. " 2>/dev/null"
            )
            if vim.v.shell_error == 0 then
              return origin_head[1]
            end
          end
          for _, branch in ipairs({ "main", "master" }) do
            vim.fn.system("git rev-parse --verify " .. branch .. " 2>/dev/null")
            if vim.v.shell_error == 0 then
              return branch
            end
          end
          return nil
        end

        local function get_repo_root()
          local root = vim.fn.systemlist("git rev-parse --show-toplevel 2>/dev/null")
          if vim.v.shell_error == 0 and #root > 0 and root[1] ~= "" then
            return root[1]
          end
          return nil
        end

        -- Remote-tracking ref for a local branch name, e.g. "origin/main".
        -- nil when there's no such ref (no remote, or never fetched).
        local function get_origin_ref(branch)
          vim.fn.system("git rev-parse --verify origin/" .. branch .. " 2>/dev/null")
          if vim.v.shell_error == 0 then
            return "origin/" .. branch
          end
          return nil
        end

        -- Upstream tracking ref for HEAD (e.g. "origin/feature-x") -- what
        -- you last pushed. nil when the current branch has no upstream
        -- configured yet (brand-new, never-pushed branch).
        local function get_upstream_ref()
          local upstream = vim.fn.systemlist(
            "git rev-parse --abbrev-ref --symbolic-full-name @{u} 2>/dev/null"
          )
          if vim.v.shell_error == 0 and #upstream > 0 and upstream[1] ~= "" then
            return upstream[1]
          end
          return nil
        end

        -- Where the current branch started: merge-base with
        -- the default branch (prefers origin/<default> over
        -- the local branch, in case the local one is stale).
        --
        -- A base already remote (origin/main) finds no
        -- origin/origin/main and is used as is.
        local function get_branch_start_commit(default_branch)
          local ref = get_origin_ref(default_branch) or default_branch
          local merge_base = vim.fn.systemlist("git merge-base HEAD " .. ref .. " 2>/dev/null")
          if vim.v.shell_error == 0 and #merge_base > 0 and merge_base[1] ~= "" then
            return merge_base[1]
          end
          return nil
        end

        local function diffview_toggle(open_fn)
          if require("diffview.lib").get_current_view() then
            close_diffview_and_restore_cursor()
          else
            open_fn()
          end
        end

        -- <leader>td: uncommitted changes -- untracked + unstaged + staged,
        -- file panel open. Bare DiffviewOpen (no rev) is the only mode that
        -- shows untracked files and splits "Changes" (unstaged) from
        -- "Staged changes" into separate panel sections.
        vim.keymap.set({ "n", "v" }, "<leader>td", function()
          diffview_toggle(function()
            vim.cmd("DiffviewOpen")
          end)
        end, { desc = "Toggle git diff (uncommitted changes)" })

        -- Toggle the file panel inside Diffview
        vim.keymap.set("n", "<leader>tm", "<Cmd>DiffviewToggleFiles<CR>", {
          desc = "Toggle git diff menu",
        })

        -- <leader>tD: diff since your last push -- everything not yet
        -- reviewed and pushed via `git push`. Falls back to the branch's
        -- starting commit (merge-base with the default branch) when
        -- there's no upstream yet (brand-new, never-pushed branch),
        -- so a first review round still has a target.
        -- Rev-comparisons are a diffview.nvim limitation: untracked files
        -- never show and staged/unstaged collapse into one "Changes" list
        -- (unlike the bare DiffviewOpen above).
        --
        -- To review from main/master,
        -- run `:DiffviewOpen origin/<default>` manually.
        vim.keymap.set("n", "<leader>tD", function()
          diffview_toggle(function()
            local target = get_upstream_ref()
            if not target then
              local base = get_base_branch()
              if not base then
                vim.notify(
                  "Could not detect upstream or base branch (main/master)",
                  vim.log.levels.WARN
                )
                return
              end
              target = get_branch_start_commit(base)
              if not target then
                vim.notify("Could not detect branch starting commit", vim.log.levels.WARN)
                return
              end
            end
            vim.cmd("DiffviewOpen " .. target)
          end)
        end, { desc = "Toggle git diff (since last pushed commit, or branch beginning)" })

        -- <leader>th: chronological commit history of current branch since base.
        -- Two-dot range = commits reachable from HEAD but not base (your branch's commits).
        vim.keymap.set("n", "<leader>th", function()
          diffview_toggle(function()
            local base = get_base_branch()
            if not base then
              vim.notify("Could not detect base branch (main/master)", vim.log.levels.WARN)
              return
            end
            vim.cmd("DiffviewFileHistory --range=" .. base .. "..HEAD")
          end)
        end, { desc = "Toggle git history (commits since base branch)" })

        -- <leader>tH: full commit history reachable from HEAD across the repo.
        -- Passing repo root as path filters to "any commit touching the tree".
        vim.keymap.set("n", "<leader>tH", function()
          diffview_toggle(function()
            local repo_root = get_repo_root()
            if not repo_root then
              vim.notify("Not in a git repository", vim.log.levels.WARN)
              return
            end
            vim.cmd("DiffviewFileHistory " .. vim.fn.fnameescape(repo_root))
          end)
        end, { desc = "Toggle git history (entire repo)" })
      end,
    },

    -- Git conflict navigation and resolution
    {
      'akinsho/git-conflict.nvim',
      version = "*",
      config = true,
    },

    -- Git blame
    {
      "f-person/git-blame.nvim",
      cmd = "GitBlameToggle",
      init = function()
        vim.g.gitblame_enabled = 0

        vim.keymap.set(
          "n",
          "<leader>tb",
          ":GitBlameToggle<CR>",
          { silent = true, desc = ":GitBlameToggle" }
        )
      end,
    },

    -- ================================
    -- Snippets
    -- ================================

    -- Snippets live inside the nvim-cmp completion engine below.
    -- I trigger them from completion, after : is typed.

    -- ================================
    -- Auto Completion
    -- ================================

    -- Main completion plugin
    {
      "hrsh7th/nvim-cmp",
      event = "InsertEnter",
      dependencies = {
        "hrsh7th/cmp-nvim-lsp",
        "hrsh7th/cmp-buffer",
        "hrsh7th/cmp-path",
        "L3MON4D3/LuaSnip",
        "saadparwaiz1/cmp_luasnip",
        "hrsh7th/cmp-nvim-lua",
        "hrsh7th/cmp-nvim-lsp-signature-help",
        "petertriho/cmp-git", -- git completions
        "f3fora/cmp-spell", -- spelling suggestions
        "kristijanhusak/vim-dadbod-completion", -- SQL DB completions
        "uga-rosa/cmp-dictionary", -- dictionary completions
        "tamago324/cmp-zsh", -- Zsh completions
        "delphinus/cmp-ctags", -- tags completions
        "hrsh7th/cmp-omni", -- Omni completions
        "andersevenrud/cmp-tmux", -- Tmux completions
        "ray-x/cmp-treesitter", -- Treesitter completions
        -- TODO: completion from browser
      },
      config = function()
        local cmp = require("cmp")
        local luasnip = require("luasnip")
        local fmt     = require("luasnip.extras.fmt").fmt

        -- Snippet helpers
        local s = luasnip.snippet
        local i = luasnip.insert_node

        luasnip.add_snippets("javascript", {
          s(
            ";if_solo",
            fmt([[
              if ({}) {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";if_else", fmt([[
              if ({}) {{
              }} else {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";if_else_if",
            fmt([[
              if ({}) {{
              }} else if () {{
              }} else {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";switch",
            fmt([[
              switch ({}) {{
                case '': {{
                }}
                default: {{
                }}
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";for_i", fmt([[
              for (let i = 0; i < {}; i++) {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";for_let", fmt([[
              for (let {} of []) {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";while",
            fmt([[
              while ({}) {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";func_decl",
            fmt([[
              function ({}) {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";func_named", fmt([[
              const {} = function () {{
              }};
            ]], { i(1, " ") })
          ),

          s(
            ";func_arr_decl",
            fmt([[
              ({}) => {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";func_arr_named",
            fmt([[
              const {} = () => {{
              }};
            ]], { i(1, " ") })
          ),

          s(
            ";class_decl",
            fmt([[
              class {} {{
                constructor() {{
                }}
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";class_meth",
            fmt([[
              {}() {{
              }}
            ]], { i(1, " ") })
          ),

          s(
            ";export",
            fmt([[
              export default {{
                {}
              }};
            ]], { i(1, " ") })
          ),

          s(
            ";import",
            fmt([[
              import {} from '';
            ]], { i(1, " ") })
          ),

          s(
            ";required",
            fmt([[
              const {} = require('');
            ]], { i(1, " ") })
          ),
        })

        -- Also apply the same set for TypeScript
        luasnip.add_snippets("typescript", luasnip.get_snippets("javascript"))

        -- Python
        -- TODO: same of javascript, but ported to Python

        -- Shell
        -- TODO: same of javascript, but ported to Shell

        -- Go
        -- TODO: same of javascript, but ported to Go

        vim.api.nvim_create_autocmd("User", {
          pattern = "LuasnipInsertNodeEnter",
          callback = function()
            vim.cmd("normal! `[=']")  -- re-indent just the snippet range
          end,
        })

        cmp.setup({
          -- Performance budget for the per-keystroke source poll. Without
          -- fetching_timeout a single slow source (process-spawning ones, or
          -- treesitter on a huge buffer) blocks the whole completion menu.
          performance = {
            debounce = 60,
            throttle = 30,
            fetching_timeout = 200,
            confirm_resolve_timeout = 80,
            async_budget = 1,
            max_view_entries = 30,
          },
          snippet = {
            expand = function(args)
              luasnip.lsp_expand(args.body)
            end
          },
          mapping = cmp.mapping.preset.insert({
            ["<Tab>"] = cmp.mapping.select_next_item(),
            ["<S-Tab>"] = cmp.mapping.select_prev_item(),
            ["<CR>"] = cmp.mapping.confirm({ select = true }),
            ["<C-Space>"] = cmp.mapping.complete(),
            ["<C-e>"] = cmp.mapping.abort()
          }),
          -- cmp_zsh and tmux gated, not dropped: both spawn a subprocess per
          -- keystroke and are documented hot spots. keyword_length=2 delays
          -- the first query until the 2nd char of the current word; cap each
          -- to max_item_count=8 to bound result-set work.
          -- cmp-tmux defaults: all_panes=false (adjacent panes only — matches
          -- "current window's panes"), capture_history=false (visible text
          -- only), trigger_characters={'.'}.
          sources = cmp.config.sources({
            { name = "nvim_lsp" },
            { name = "nvim_lsp_signature_help" },
            { name = "luasnip" },
            { name = "nvim_lua" },
            { name = "buffer" },
            { name = "path" },
            { name = "treesitter" },
            { name = "omni" },
            { name = "cmp_zsh", keyword_length = 2, max_item_count = 8 },
            { name = "tmux",    keyword_length = 2, max_item_count = 8 },
          }),
          formatting = {
            format = function(entry, vim_item)
              vim_item.menu = ({
                nvim_lsp = "[LSP]",
                nvim_lsp_signature_help = "[Sign]",
                luasnip = "[Snip]",
                buffer = "[Buf]",
                path = "[Path]",
                nvim_lua = "[Lua]",
                treesitter = "[Tree]",
                omni = "[Omni]",
                cmp_zsh = "[Zsh]",
                tmux = "[Tmux]",
              })[entry.source.name] or ""
              return vim_item
            end
          }
        })
      end
    },

    {
      "neovim/nvim-lspconfig",
      version = "^1.0.0",
      config = function()
        local capabilities = require("cmp_nvim_lsp").default_capabilities()

        -- Native LSP setup for Neovim 0.11+
        vim.api.nvim_create_autocmd("FileType", {
          pattern = { "javascript", "typescript", "javascriptreact", "typescriptreact" },
          callback = function()
            vim.lsp.start({
              name = "tsserver",
              cmd = { "typescript-language-server", "--stdio" },
              root_dir = vim.fs.root(0, { "package.json", "tsconfig.json", ".git" }),
              capabilities = capabilities,
              on_attach = function(client, _)
                client.server_capabilities.documentFormattingProvider = false
              end,
            })
          end,
        })

        -- Remaining servers are configured through lspconfig
        local lspconfig = require("lspconfig")

        local on_attach = function(client, _)
          if client.name == "ts_ls" then
            client.server_capabilities.documentFormattingProvider = false
          end
        end

        -- LSP servers handled by lspconfig
        local servers = {
          "pyright",      -- Python
          "gopls",        -- Go
          "dockerls",     -- Docker
          "html",         -- HTML
          "cssls",        -- CSS
          "jsonls",       -- JSON
          "yamlls",       -- YAML
          "prismals",     -- Prisma
          "sqlls",        -- SQL
          "terraformls",  -- Terraform
          "lua_ls",       -- Lua
          "bashls",       -- Shell scripts
        }

        for _, server in ipairs(servers) do
          local opts = {
            capabilities = capabilities,
            on_attach = on_attach,
          }

          -- lua_ls: redirect cache to a user-writable path.
          -- Globals/workspace settings live in `.luarc.json` so every lua_ls
          -- invoker (nvim, CLI, CI linters, IDE harnesses) gets the same config.
          if server == "lua_ls" then
            opts.cmd = {
              "lua-language-server",
              "--logpath=" .. vim.fn.stdpath("cache") .. "/lua-language-server",
              "--metapath=" .. vim.fn.stdpath("cache") .. "/lua-language-server/meta",
            }
          end

          lspconfig[server].setup(opts)
        end

        -- Keymaps
        vim.keymap.set(
          "n",
          "gd",
          vim.lsp.buf.definition,
          { desc = "Go to definition" }
        )

        vim.keymap.set(
          "n",
          "gi",
          vim.lsp.buf.implementation,
          { desc = "Go to implementation" }
        )

        vim.keymap.set(
          "n",
          "gr",
          vim.lsp.buf.references,
          { desc = "Show references" }
        )

        vim.keymap.set(
          "n",
          "<leader>vs",
          vim.lsp.buf.hover,
          { desc = "Show signature/doc" }
        )

        vim.keymap.set(
          "n",
          "<leader>r",
          vim.lsp.buf.rename,
          { desc = "Rename symbol" }
        )

        vim.keymap.set("n", "<leader>f", function()
          -- Auto fix imports first
          local params = {
            textDocument = vim.lsp.util.make_text_document_params(),
            context = { only = { "source.addMissingImports.ts" } },
            range = {
              start = { line = 0, character = 0 },
              ["end"] = { line = vim.fn.line("$") - 1, character = 0 },
            },
          }

          vim.lsp.buf_request(0, "textDocument/codeAction", params, function(err, actions)
            if err then
              vim.notify("LSP error: " .. err.message, vim.log.levels.ERROR)
              return
            end

            if not actions or vim.tbl_isempty(actions) then
              vim.notify("No import fixes available", vim.log.levels.INFO)
              -- Still format even if no imports found
              vim.lsp.buf.format({ async = true })
              return
            end

            local action = actions[1]

            local function after_imports()
              -- Delay formatting slightly to ensure edits are applied after
              vim.defer_fn(function()
                vim.lsp.buf.format({ async = true })
              end, 10)
            end

            if action.edit then
              vim.lsp.util.apply_workspace_edit(action.edit, "utf-16")
            end

            if action.command then
              vim.lsp.buf.execute_command(action.command)
              after_imports()
            else
              after_imports()
            end
          end)
        end, { desc = "Auto Fix Lint/Formatting/Imports" })

        vim.keymap.set("n", "<leader>vd", function()
          local opts = {
            focusable = true,
            close_events = { "BufLeave", "CursorMoved", "InsertEnter", "FocusLost" },
            border = "rounded",
            source = "always",
            prefix = "",
            scope = "line", -- show all diagnostics on the current line
          }
          vim.diagnostic.open_float(nil, opts)
        end, { noremap = true, silent = true , desc = "Show diagnostic for current line" })
      end,
    },

    -- ================================
    -- Lint
    -- ================================

    {
      "nvimtools/none-ls-extras.nvim",
    },

    {
      "nvimtools/none-ls.nvim",
      dependencies = { "nvimtools/none-ls-extras.nvim" },
      config = function()
        local null_ls = require("null-ls")
        local diagnostics = null_ls.builtins.diagnostics

        -- Use eslint_d from none-ls-extras
        local eslint_d = require("none-ls.diagnostics.eslint_d")
        local eslint_d_format = require("none-ls.formatting.eslint_d")

        null_ls.setup({
          debug = false,
          sources = {
            -- ESLint diagnostics (from none-ls-extras)
            eslint_d.with({
              condition = function(utils)
                return utils.root_has_file({
                  ".eslintrc",
                  ".eslintrc.js",
                  ".eslintrc.json",
                  "package.json",
                })
              end,
            }),

            -- ESLint formatting (also from none-ls-extras)
            eslint_d_format.with({
              condition = function(utils)
                return utils.root_has_file({
                  ".eslintrc",
                  ".eslintrc.js",
                  ".eslintrc.json",
                  "package.json",
                })
              end,
            }),

            -- Lua
            -- Done via LSP

            -- Python
            -- Done via LSP

            -- Shell
            -- Done via LSP

            -- YAML
            diagnostics.yamllint,
          },
        })
      end,
    },

    -- ================================
    -- AI
    -- ================================

    -- VS Code-parity Claude Code integration (editable diffs).
    -- See CLAUDE.md for the /ide separate-pane and multi-instance workflow.
    {
      "coder/claudecode.nvim",
      -- VeryLazy, not command-lazy: the WebSocket server must be up for `/ide`
      -- discovery to find this neovim before any command is invoked.
      event = "VeryLazy",
      config = function()
        require("claudecode").setup({
          -- claude runs in a separate tmux pane, never inside neovim;
          -- "none" also avoids the otherwise-required snacks.nvim dependency.
          terminal = { provider = "none" },
          -- vertical | horizontal
          diff_opts = { layout = "vertical" },
        })

        -- Full-screen 2-pane diff when Claude edits a file that isn't on screen.
        -- The plugin reuses the current window for a clean 2-pane diff only when
        -- that window already shows the diff's original file; for any other file
        -- it opens the original in a 3rd split, leaving the previous file beside
        -- the diff. Pre-loading the original into the target window makes the
        -- plugin's own reuse path fire, so the diff replaces the current buffer
        -- and fills the screen with just the two panes.
        --
        -- Rides a private (_-prefixed) plugin function. The plugin's reuse-vs-
        -- split decision is a raw string compare of the window's buffer name
        -- against old_file_path; `:edit` resolves symlinks (e.g. /tmp ->
        -- /private/tmp on macOS), so we resolve old_file_path to its real path
        -- on both sides to keep that compare true. Write-back is unaffected --
        -- the plugin records the diff against the websocket's own path, not this.
        -- On a plugin rewrite the override silently stops applying; worst case is
        -- the stock 3-pane layout, never a broken diff.
        local ok_ccdiff, ccdiff = pcall(require, "claudecode.diff")
        if ok_ccdiff and type(ccdiff._create_diff_view_from_window) == "function" then
          local orig_create_diff_view = ccdiff._create_diff_view_from_window
          ccdiff._create_diff_view_from_window = function(
            target_window, old_file_path, new_buffer, tab_name,
            is_new_file, terminal_win_in_new_tab, existing_buffer
          )
            if not is_new_file and old_file_path and vim.fn.filereadable(old_file_path) == 1 then
              old_file_path = vim.fn.resolve(vim.fn.fnamemodify(old_file_path, ":p"))
              if target_window
                 and vim.api.nvim_win_is_valid(target_window)
                 and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(target_window)) ~= old_file_path then
                pcall(vim.api.nvim_win_call, target_window, function()
                  vim.cmd("edit " .. vim.fn.fnameescape(old_file_path))
                end)
              end
            end
            return orig_create_diff_view(
              target_window, old_file_path, new_buffer, tab_name,
              is_new_file, terminal_win_in_new_tab, existing_buffer
            )
          end
        end

        -- After a diff closes (accept OR reject), the plugin leaves the cursor
        -- at its pre-diff spot -- jump to the first changed line instead, so
        -- review continues where the edit was. No built-in cursor option exists,
        -- so this rides the plugin's Opened/Closed User events.
        local first_changed = {}
        local function resolve(p) return (p and vim.loop.fs_realpath(p)) or p end
        local jump_grp = vim.api.nvim_create_augroup("ClaudeCodeAcceptJump", { clear = true })

        -- On open, record where the change starts: proposed buffer vs the
        -- original on disk. The plugin refuses to diff a dirty file, so disk
        -- still holds the original here. Pure comparison -- never moves the cursor.
        vim.api.nvim_create_autocmd("User", {
          group = jump_grp,
          pattern = "ClaudeCodeDiffOpened",
          callback = function(ev)
            local d = ev.data or {}
            if not (d.file_path and d.diff_window and vim.api.nvim_win_is_valid(d.diff_window)) then
              return
            end
            local orig = vim.fn.filereadable(d.file_path) == 1 and vim.fn.readfile(d.file_path) or {}
            local prop = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(d.diff_window), 0, -1, false)
            local first = 1
            for i = 1, math.max(#orig, #prop) do
              if orig[i] ~= prop[i] then
                first = i
                break
              end
            end
            first_changed[resolve(d.file_path)] = first
          end,
        })

        -- Re-enable soft wrap on both diff panes. `:diffthis` (used by the
        -- plugin) force-resets 'wrap' to off, so long lines run off-screen and
        -- are hard to review. The global FilterWritePre wrap-on-diff handler only
        -- covers external vimdiff, never :diffthis -- this covers claudecode's.
        vim.api.nvim_create_autocmd("User", {
          group = jump_grp,
          pattern = "ClaudeCodeDiffOpened",
          callback = function(ev)
            local d = ev.data or {}
            for _, win in ipairs({ d.diff_window, d.target_window }) do
              if win and vim.api.nvim_win_is_valid(win) then
                vim.api.nvim_set_option_value("wrap", true, { win = win })
              end
            end
          end,
        })

        -- On close (any reason), focus the file's window and jump to that line.
        -- Deferred so it runs after the plugin's own layout/cursor cleanup.
        vim.api.nvim_create_autocmd("User", {
          group = jump_grp,
          pattern = "ClaudeCodeDiffClosed",
          callback = function(ev)
            local d = ev.data or {}
            local key = resolve(d.file_path)
            local line = first_changed[key]
            first_changed[key] = nil
            if not (key and line) then return end
            vim.defer_fn(function()
              for _, w in ipairs(vim.api.nvim_list_wins()) do
                local b = vim.api.nvim_win_get_buf(w)
                if resolve(vim.api.nvim_buf_get_name(b)) == key then
                  vim.api.nvim_set_current_win(w)
                  local lc = vim.api.nvim_buf_line_count(b)
                  vim.api.nvim_win_set_cursor(w, { math.min(line, lc), 0 })
                  vim.api.nvim_win_call(w, function() vim.cmd("normal! zvzz") end)
                  return
                end
              end
            end, 50)
          end,
        })
      end,
    },

    -- ================================
    -- Previewers
    -- ================================

    -- In-buffer Markdown rendering (headings, code blocks, checkboxes)
    {
      "MeanderingProgrammer/render-markdown.nvim",
      dependencies = { "nvim-tree/nvim-web-devicons" },
      ft = { "markdown", "ghmarkdown" },
      opts = {
        render_modes = true,
        code = { style = "full", border = "thin" },
        heading = { position = "inline" },
        checkbox = { enabled = true },

        -- Line between body rows, so wrapped
        -- multi-line cells don't blur together.
        pipe_table = { grid = true },
      },
      init = function()
        vim.keymap.set(
          "n",
          "<leader>vm",
          "<cmd>RenderMarkdown toggle<cr>",
          { silent = true, desc = "Toggle in-buffer Markdown rendering" }
        )
      end,
    },

    -- Inline image & rendered-mermaid viewer for Markdown buffers.
    -- Only the image module is enabled -- snacks.nvim's other modules
    -- (dashboard, notifier, indent, etc.) stay off since each is opt-in.
    {
      "folke/snacks.nvim",
      ft = { "markdown", "ghmarkdown" },
      opts = {
        image = {
          enabled = true,
          -- Aspect ratio is always preserved by snacks (util.fit scales one axis
          -- to the other); max_width/max_height are just the bounding box in cells.
          -- auto_resize re-fits on WinResized so the image follows pane resizes.
          -- (A wide diagram fills the width; a tall one is height-bound and stays
          -- narrower -- a consequence of preserving proportion, not a setting.)
          doc = {
            inline = true,
            float = true,
            max_height = 9999,
            auto_resize = true,
            -- snacks has no percentage width and its box = full window width
            -- (gutter included), so a 100%-wide image spills past the number
            -- column and gets clipped. on_update_pre runs just before state()
            -- reads max_width, so recompute 90% of the live window width here;
            -- auto_resize re-fires it on every resize, keeping the margin exact.
            on_update_pre = function(p)
              local win = vim.fn.bufwinid(p.buf)
              local w = win ~= -1 and vim.api.nvim_win_get_width(win) or vim.o.columns
              p.opts.max_width = math.max(1, math.floor(w * 0.90))
            end,
          },
          convert = {
            -- snacks never upscales past the source PNG's native resolution, so a
            -- bigger box alone stays small; render mermaid at 3x to fill it.
            -- Default theme draws dark ink for a light canvas, so give it a white
            -- background (not transparent) or it has no contrast on a dark editor.
            mermaid = function()
              return { "-i", "{src}", "-o", "{file}", "-b", "white", "-t", "default", "-s", "3" }
            end,
          },
        },
      },
    },

    -- ================================
    -- Text Alignment
    -- ================================

    {
      "junegunn/vim-easy-align",
      keys = {
        { "ga", "<Plug>(EasyAlign)", mode = { "n", "x" }, desc = "Easy Align" },
      },
    },
  },
})

-- Custom indentation conversion commands
-- Convert spaces to tabs
vim.api.nvim_create_user_command("ToTabs", function()
  local view = vim.fn.winsaveview()

  vim.cmd([[set noexpandtab]])
  vim.cmd([[retab!]])

  vim.fn.winrestview(view)

  vim.notify("Converted spaces to tabs", vim.log.levels.INFO)
end, {})

-- Convert to 2 spaces
vim.api.nvim_create_user_command("To2Spaces", function()
  local view = vim.fn.winsaveview()

  -- Set values for 2-space indentation
  vim.bo.tabstop = 2
  vim.bo.shiftwidth = 2
  vim.bo.softtabstop = 2
  vim.bo.expandtab = true

  vim.cmd([[retab]])

  -- Reindent the entire file
  vim.cmd([[normal! gg=G]])

  vim.fn.winrestview(view)

  vim.notify("Converted to 2-space indentation", vim.log.levels.INFO)
end, {})

-- Convert to 4 spaces
vim.api.nvim_create_user_command("To4Spaces", function()
  local view = vim.fn.winsaveview()

  -- Set values for 4-space indentation
  vim.bo.tabstop = 4
  vim.bo.shiftwidth = 4
  vim.bo.softtabstop = 4
  vim.bo.expandtab = true

  vim.cmd([[retab]])

  -- Reindent the entire file
  vim.cmd([[normal! gg=G]])

  vim.fn.winrestview(view)

  vim.notify("Converted to 4-space indentation", vim.log.levels.INFO)
end, {})

vim.cmd.colorscheme(colorscheme)
