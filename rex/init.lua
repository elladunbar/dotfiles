-- Rex config, migrated from tmux (~/.config/tmux/tmux.conf) and Ghostty (~/.config/ghostty).

-- tmux prefix ctrl+space: pass it through to programs when pressed twice
rex.bind("ctrl+space>ctrl+space", "pane.send_key", { key = "ctrl+space" })

-- tmux.conf:51
rex.bind("ctrl+space>r", "client.config.reload")

-- tmux.conf:56-58 pane management
rex.bind("ctrl+space>v", "pane.split", { direction = "right" })
rex.bind("ctrl+space>s", "pane.split", { direction = "down" })
-- tmux's kill-pane also closes the window when it was the last pane. Rex's pane.close
-- won't close a tab's last pane, but the server's block.close does (unless keep_last).
rex.action{
  name  = "close_pane",
  title = "Close pane, and its tab if it was the last pane",
  run   = function(ctx, args)
    if not ctx.block_id then return end
    rex.call("block.close", { session_id = ctx.session_id, block_id = ctx.block_id, undoable = true })
  end,
}
rex.bind("ctrl+space>x", "close_pane")

-- tmux.conf:61 window (tab) management
rex.bind("ctrl+space>c", "client.tab.new")

-- tmux defaults: next-window / previous-window
rex.bind("ctrl+space>n", "client.tab.next")
rex.bind("ctrl+space>p", "client.tab.previous")

-- tmux default: copy-mode
rex.bind("ctrl+space>[", "pane.copy_mode.enter")

-- ctrl+shift+jk jumps between shell prompts (fish emits the prompt marks), like
-- ctrl+hjkl moves between panes. Rex has no copy-mode-only bindings, so this is global.
-- The prompt jump only scrolls the view, and copy mode has no prompt motion, so
-- follow the jump with a move to the top of the screen, where the prompt lands.
-- (rex.client.queue only works inside a rex.action's run, not a function binding.)
for key, dir in pairs{ k = "previous", j = "next" } do
  rex.action{
    name  = "prompt_" .. dir,
    title = "Jump to " .. dir .. " prompt, moving the copy mode cursor too",
    run   = function(ctx, args)
      rex.client.queue("client.prompt." .. dir, {})
      rex.client.queue("pane.copy_mode.move", { to = "screen_top" })
    end,
  }
  rex.bind("ctrl+shift+" .. key, "prompt_" .. dir)
end

-- ctrl+hjkl moves between Rex panes, except in a pane running (n)vim,
-- which gets the key so it can move between its own windows. At its edge, nvim calls
-- `rex focus <dir>` (see nvim/lua/rex.lua).
local vim_names = { vi = true, vim = true, nvim = true, view = true, vimdiff = true, nvimdiff = true }

local function runs_vim(ctx)
  local ok, p = pcall(rex.call, "block.method",
    { session_id = ctx.session_id, block_id = ctx.block_id, method = "process" })
  local fg = ok and p and p.foreground
  if not fg then return false end
  for _, path in ipairs{ fg.argv0 or "", fg.name or "" } do
    -- "/nix/store/.../bin/.nvim-wrapped" -> "nvim"
    local name = path:match("[^/]*$"):gsub("^[-.]+", ""):gsub("%-wrapped$", "")
    if vim_names[name] then return true end
  end
  return false
end

for key, direction in pairs{ h = "left", j = "down", k = "up", l = "right" } do
  rex.bind("ctrl+" .. key, function(ctx)
    if not ctx.block_id or runs_vim(ctx) then return false end -- pass the key through
    rex.call("session.focus_direction", { session_id = ctx.session_id, direction = direction })
    return true
  end)
end
