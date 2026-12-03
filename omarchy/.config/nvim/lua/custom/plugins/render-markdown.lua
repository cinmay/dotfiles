-- Renders Markdown in place: headings, lists, code blocks, and tables.
return {
	{
		"MeanderingProgrammer/render-markdown.nvim",
		dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-tree/nvim-web-devicons" },
		-- Loaded at startup: when lazy-loaded on the markdown filetype, it skips the buffer that triggered loading.
		lazy = false,
		opts = {
			-- Only the read-only Claude history is rendered. Prompts and Markdown files stay raw,
			-- since rendering hides the syntax you are editing.
			ignore = function(buf)
				return vim.api.nvim_buf_get_name(buf) ~= "claude://history"
			end,
			-- The mode is Neovim's, not the window's: without this, typing in the prompt shows the
			-- history raw. The history is read-only, so it can stay rendered in every mode.
			render_modes = true,
			-- Its debounce runs the first update and drops the rest for 100 ms, so the last chunk of a
			-- streamed reply stayed raw. The chat already batches its updates (40 ms).
			debounce = 0,
		},
	},
}
