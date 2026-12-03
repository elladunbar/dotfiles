-- Rex config, migrated from tmux (~/.config/tmux/tmux.conf) and Ghostty (~/.config/ghostty).

-- tmux prefix ctrl+space: pass it through to programs when pressed twice
rex.bind("ctrl+space>ctrl+space", "pane.send_key", { key = "ctrl+space" })

-- tmux.conf:51
rex.bind("ctrl+space>r", "client.config.reload")

-- tmux.conf:56-58 pane management
rex.bind("ctrl+space>v", "pane.split", { direction = "right" })
rex.bind("ctrl+space>s", "pane.split", { direction = "down" })
rex.bind("ctrl+space>x", "pane.close")

-- tmux.conf:61-62 window (tab) management
rex.bind("ctrl+space>c", "client.tab.new")
rex.bind("ctrl+space>shift+7", "client.tab.close")
