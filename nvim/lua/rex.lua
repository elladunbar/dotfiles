-- ctrl+hjkl moves between nvim windows, and at the edge on into the next Rex pane.
-- rex/init.lua passes ctrl+hjkl through to nvim instead of moving focus itself.
local directions = { h = "left", j = "down", k = "up", l = "right" }

for key, direction in pairs(directions) do
	vim.keymap.set("n", "<c-" .. key .. ">", function()
		local win = vim.api.nvim_get_current_win()
		vim.cmd.wincmd(key)
		if vim.env.REX_BLOCK and vim.api.nvim_get_current_win() == win then
			local rex = vim.env.REX_BIN_DIR and (vim.env.REX_BIN_DIR .. "/rex") or "rex"
			vim.system({ rex, "focus", direction })
		end
	end, { desc = "Navigate " .. direction })
end
