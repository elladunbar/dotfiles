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
