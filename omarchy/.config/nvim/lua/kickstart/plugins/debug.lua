return {
	{
		"mfussenegger/nvim-dap",
		dependencies = {
			-- Debugger UI, and the async library it needs
			"rcarriga/nvim-dap-ui",
			"nvim-neotest/nvim-nio",

			-- Installs the debug adapters
			"mason-org/mason.nvim",
			"jay-babu/mason-nvim-dap.nvim",

			"leoluz/nvim-dap-go",
		},
		config = function()
			local dap = require("dap")
			local dapui = require("dapui")

			dapui.setup()
			local mason_dap = require("mason-nvim-dap")
			mason_dap.setup({
				automatic_installation = true,
				handlers = {
					-- Every installed adapter gets mason-nvim-dap's defaults...
					mason_dap.default_setup,
					-- ...except .NET (netcoredbg), whose default launch makes you pick
					-- among every DLL in bin/Debug and skips the build.
					coreclr = function(config)
						local dotnet = require("custom.dotnet_debug")
						config.adapters = vim.tbl_extend("force", config.adapters, {
							enrich_config = dotnet.enrich_config,
						})
						config.configurations = dotnet.configurations
						mason_dap.default_setup(config)
					end,
				},
				ensure_installed = { "delve", "coreclr" },
			})

			vim.keymap.set("n", "<leader>dD", dap.disconnect, { desc = "Disconnect" })
			vim.keymap.set("n", "<leader>dP", dap.pause, { desc = "Pause" })
			vim.keymap.set("n", "<leader>dl", dap.run_last, { desc = "Run last" })

			vim.keymap.set("n", "<leader>di", dap.step_into, { desc = "Step into" })
			vim.keymap.set("n", ",i", dap.step_into, { desc = "Step into" })
			vim.keymap.set("n", "<leader>do", dap.step_over, { desc = "Step over" })
			vim.keymap.set("n", ",o", dap.step_over, { desc = "Step over" })

			vim.keymap.set("n", "<leader>dt", dap.terminate, { desc = "Terminate" })
			vim.keymap.set("n", ",t", dap.terminate, { desc = "Terminate" })

			vim.keymap.set("n", "<leader>db", dap.toggle_breakpoint, { desc = "Toggle breakpoint" })
			vim.keymap.set("n", ",b", dap.toggle_breakpoint, { desc = "Toggle breakpoint" })

			vim.keymap.set("n", "<leader>dg", dap.run_to_cursor, { desc = "Run to cursor" })
			vim.keymap.set("n", "<leader>dc", dap.continue, { desc = "Continue" })
			vim.keymap.set("n", ",c", dap.continue, { desc = "Continue" })
			vim.keymap.set("n", "<leader>dr", dap.restart, { desc = "Restart" })
			vim.keymap.set("n", ",r", dap.restart, { desc = "Restart" })

			vim.keymap.set("n", "<leader>dx", dapui.toggle, { desc = "Toggle UI" })
			vim.keymap.set("n", "<leader>du", function()
				dapui.eval(nil, { enter = true })
			end, { desc = "Eval var under cursor" })

			-- The UI follows the session: open when it starts, close when it ends.
			dap.listeners.after.event_initialized.dapui_config = dapui.open
			dap.listeners.before.event_terminated.dapui_config = dapui.close
			dap.listeners.before.event_exited.dapui_config = dapui.close

			require("dap-go").setup({
				delve = {
					-- On Windows delve must be run attached or it crashes.
					-- See https://github.com/leoluz/nvim-dap-go/blob/main/README.md#configuring
					detached = vim.fn.has("win32") == 0,
				},
			})
		end,
	},
}
