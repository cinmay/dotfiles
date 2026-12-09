local M = {}

M.config = {
	command = "claude",
	done_sound = vim.fn.stdpath("config") .. "/lua/custom/codex/done.mp3",
	desktop_notify = "notify-send",
	prompt_height = 18,
	-- Characters per line of prose in the history; code and tables may run wider.
	reading_width = 80,
	-- Show tool calls and link targets as notes in the right margin, when there is room.
	margin_notes = true,
}

local mode_names = {
	default = "Manual",
	acceptEdits = "Accept edits",
	plan = "Plan",
	auto = "Auto",
	dontAsk = "Don't ask",
	bypassPermissions = "Bypass permissions",
}
-- Bypass is left out of the menu: Claude Code only allows it when launched with a flag.
local selectable_modes = { "default", "acceptEdits", "plan", "auto", "dontAsk" }
-- Left out of the command picker: they would change state behind the winbar, or only
-- mean something in the terminal UI. Names starting with "__" are internal too.
local hidden_commands = {
	model = true, -- <leader>am
	effort = true, -- <leader>am
	clear = true, -- <leader>ana
	color = true,
	focus = true,
	heapdump = true,
	agents = true, -- Removed from Claude Code.
	["extra-usage"] = true, -- Renamed to /usage-credits.
	["workflow-launch-exec"] = true, -- Server-launched sessions only.
}

local state = { entries = {}, tools = {}, requests = {}, agents = {}, status = "Ready", busy = false }
local sessions = require("custom.claude.sessions")
local reading = require("custom.claude.reading")
local process, timer
local history_buf, prompt_buf, request_buf, history_win, prompt_win
local agents_buf, agents_win
local render_pending = false
local return_state, history_view, prompt_view
local changing_layout = false
-- Drafts are kept on disk so they survive restarting Neovim; reading positions only in memory.
local draft_dir = vim.fn.stdpath("state") .. "/claude-drafts"
local views = {}

local function notify(message, level)
	vim.notify("Claude: " .. message, level or vim.log.levels.INFO)
end

local function valid(win)
	return win and vim.api.nvim_win_is_valid(win)
end

local function stop_timer()
	if timer then
		timer:stop()
		timer:close()
		timer = nil
	end
end

local function model_name()
	for _, model in ipairs(state.models or {}) do
		if model.value ~= "default" and model.resolvedModel == state.model then
			return model.displayName
		end
	end
	return state.model or "default model"
end

local function title()
	if not valid(history_win) then
		return
	end
	local elapsed = state.elapsed or 0
	if state.started then
		elapsed = math.floor((vim.uv.hrtime() - state.started) / 1e9)
	end
	local parts = {
		"Claude",
		model_name(),
		state.effort or "default effort",
		mode_names[state.mode] or state.mode or "loading mode",
		#state.requests > 0 and "Response required" or state.status,
		string.format("%02d:%02d", math.floor(elapsed / 60), elapsed % 60),
	}
	if state.context_tokens and state.context_window then
		table.insert(parts, string.format("ctx %d%%", math.floor(state.context_tokens * 100 / state.context_window + 0.5)))
	elseif state.context_tokens then
		table.insert(parts, string.format("ctx %dk", math.floor(state.context_tokens / 1000 + 0.5)))
	end
	if state.five_hour then
		table.insert(parts, "5h " .. state.five_hour .. "%")
	end
	if state.remote_url then
		table.insert(parts, state.bridge == "connected" and "Remote" or "Remote: " .. (state.bridge or "starting"))
	end
	vim.wo[history_win].winbar = (" " .. table.concat(parts, " · ") .. " "):gsub("%%", "%%%%")
end

local function add(entry)
	table.insert(state.entries, entry)
	return entry
end

local function describe_tool(block)
	local input = block.input or {}
	local detail = input.command
		or input.file_path
		or input.notebook_path
		or input.pattern
		or input.url
		or input.query
		or input.description
		or input.skill
		or (input.questions and input.questions[1] and input.questions[1].question)
	if type(detail) ~= "string" then
		return block.name
	end
	detail = detail:gsub("\n.*", " …")
	if state.cwd and vim.startswith(detail, state.cwd .. "/") then
		detail = detail:sub(#state.cwd + 2)
	end
	return block.name .. " " .. detail
end

-- Subagents run in the background and often outlive the turn that started them, so the
-- history's winbar says Done while they work. A popup over the history lists them until
-- they finish; it shows only while the chat is on screen.
local function show_agents()
	if not valid(history_win) or #state.agents == 0 then
		if valid(agents_win) then
			vim.api.nvim_win_close(agents_win, true)
		end
		agents_win = nil
		return
	end
	local lines, width = {}, 1
	for _, agent in ipairs(state.agents) do
		local line = agent.description
		if agent.activity and agent.activity ~= agent.description then
			line = line .. " · " .. agent.activity
		end
		line = " " .. line .. " "
		table.insert(lines, line)
		width = math.max(width, vim.fn.strdisplaywidth(line))
	end
	if not agents_buf or not vim.api.nvim_buf_is_valid(agents_buf) then
		agents_buf = vim.api.nvim_create_buf(false, true)
	end
	vim.api.nvim_buf_set_lines(agents_buf, 0, -1, false, lines)
	local history_width = vim.api.nvim_win_get_width(history_win)
	local config = {
		relative = "win",
		win = history_win,
		anchor = "NE",
		row = 0,
		col = history_width,
		width = math.max(1, math.min(width, history_width - 4)),
		height = #lines,
		border = "rounded",
		title = " Subagents ",
		title_pos = "center",
		style = "minimal",
		focusable = false,
		zindex = 40, -- Below notifications (50), which share the top-right corner.
	}
	if valid(agents_win) then
		vim.api.nvim_win_set_config(agents_win, config)
	else
		config.noautocmd = true
		agents_win = vim.api.nvim_open_win(agents_buf, false, config)
		vim.wo[agents_win].wrap = false
	end
end

local function render()
	if not history_buf or not vim.api.nvim_buf_is_valid(history_buf) then
		return
	end
	local lines = { "# Claude", "", "Directory: " .. (state.cwd or vim.fn.getcwd()) }
	if state.session_id then
		-- The CLI's /resume list hides sessions started with `claude -p`, so the history gives the
		-- command, on a line of its own to yank. Resuming runs Claude in the current directory,
		-- hence the cd.
		local cwd = vim.fn.shellescape(state.cwd or vim.fn.getcwd())
		table.insert(lines, "Resume in a terminal:")
		table.insert(lines, "cd " .. cwd .. " && claude --resume " .. state.session_id)
	end
	-- What reading.lua draws over the text: labels, rules, dimmed lines and margin notes.
	local page = {
		width = reading.width(history_win, M.config.reading_width),
		labels = {},
		rules = {},
		hidden = {},
		dim = {},
		notes = {},
	}
	for line = 3, #lines do
		page.dim[line] = true -- The directory and resume command are reference, not reading.
	end
	local function add_text(text)
		vim.list_extend(lines, vim.split(text, "\n", { plain = true }))
	end
	local function add_prose(text)
		add_text(reading.wrap(text, page.width))
	end
	-- A heading marks a change of speaker, not each text block: Claude's reply reads as one
	-- turn, however many tool calls it makes. Each prompt starts a new exchange.
	-- anchor: the line a tool call's margin note goes beside, the latest text of the turn.
	local speaker, last_kind, anchor
	local function speak(heading, role)
		if speaker == heading and role ~= "you" then
			return
		end
		speaker = heading
		table.insert(lines, "")
		if role == "you" then
			table.insert(lines, "") -- More space before an exchange than within it.
		end
		-- A comment, not a heading: it marks the speaker for Copilot and yanking, without the
		-- heading styling. On screen the label hangs in the margin beside the first line of the
		-- turn, and only a new exchange gets a rule.
		table.insert(lines, "<!-- " .. heading .. " -->")
		if role == "you" then
			page.rules[#lines] = true
		else
			page.hidden[#lines] = true
		end
		table.insert(lines, "")
		page.hidden[#lines] = true
		page.labels[#lines + 1] = role
		anchor = #lines + 1
	end
	for _, entry in ipairs(state.entries) do
		if entry.kind == "user" then
			speak(entry.remote and "You (remote)" or "You", "you")
			add_prose(entry.text)
		elseif entry.kind == "assistant" or entry.kind == "tool" then
			local continuing = speaker == "Claude"
			speak("Claude", "claude")
			if entry.kind == "assistant" then
				if continuing then
					table.insert(lines, "")
				end
				add_prose(entry.text)
				anchor = #lines
			else
				-- Consecutive tool calls are one group, single-spaced.
				if continuing and last_kind ~= "tool" then
					table.insert(lines, "")
				end
				-- Activity, not reading: one line each, cut at the text column, keeping the status.
				local status = " · " .. entry.status
				local room = page.width - 2 - vim.fn.strdisplaywidth(status)
				local text = entry.text
				if vim.fn.strdisplaywidth(text) > room then
					text = vim.fn.strcharpart(text, 0, room - 1) .. "…"
				end
				table.insert(lines, "• " .. text .. status)
				page.dim[#lines] = true
				-- Beside the text that announced the call, or the label when nothing did.
				table.insert(page.notes, { line = anchor, text = "• " .. (entry.note or entry.text) })
			end
		elseif entry.kind == "plan" then
			speak("Plan", "plan")
			add_prose(entry.text)
		elseif entry.kind == "notice" then
			table.insert(lines, "")
			add_text("> " .. reading.wrap(entry.text, page.width - 2):gsub("\n", "\n> "))
		end
		last_kind = entry.kind
	end
	if state.error then
		speak("Error", "error")
		add_prose(state.error)
	end
	if #state.entries == 0 then
		add_text("\nWrite a prompt below. <leader>as sends.")
	end
	local follow = valid(history_win)
		and vim.api.nvim_win_get_buf(history_win) == history_buf
		and vim.api.nvim_win_get_cursor(history_win)[1] >= vim.api.nvim_buf_line_count(history_buf) - 1
	vim.bo[history_buf].modifiable = true
	vim.api.nvim_buf_set_lines(history_buf, 0, -1, false, lines)
	vim.bo[history_buf].modifiable = false
	-- render-markdown redraws on TextChanged, which Neovim fires only for the current buffer,
	-- and replies arrive while you are in the prompt.
	local has_renderer, renderer = pcall(require, "render-markdown")
	if has_renderer and valid(history_win) then
		renderer.render({ buf = history_buf, win = history_win })
	end
	reading.decorate(history_buf, history_win, lines, page, M.config.margin_notes)
	if follow then
		vim.api.nvim_win_set_cursor(history_win, { #lines, 0 })
	end
	title()
	show_agents()
end

local function schedule_render()
	if render_pending then
		return
	end
	render_pending = true
	vim.defer_fn(function()
		render_pending = false
		render()
	end, 40)
end

-- Swapping the prompt window's buffer is a layout change, not navigation away from the chat.
local function set_prompt_window(buf, winbar)
	changing_layout = true
	vim.api.nvim_win_set_buf(prompt_win, buf)
	vim.wo[prompt_win].winbar = winbar
	vim.wo[prompt_win].wrap = true
	changing_layout = false
end

local function show_request()
	local request = state.requests[1]
	title()
	if not valid(prompt_win) then
		if request then
			notify("needs your response. Open the chat to answer.", vim.log.levels.WARN)
		end
		return
	end
	if not request then
		if vim.api.nvim_win_get_buf(prompt_win) ~= prompt_buf then
			set_prompt_window(prompt_buf, " Prompt · <leader>as send ")
		end
		return
	end
	local view = require("custom.claude.requests").view(request.request)
	local step = {}
	request.step = step
	local function current()
		return not request.resolved and request.step == step
	end
	local function respond(response)
		if not current() then
			return
		end
		request.resolved = true
		table.remove(state.requests, 1)
		process:respond(request.request_id, response)
		show_request()
	end
	local lines = vim.list_extend({}, view.lines)
	table.insert(lines, "")
	for _, action in ipairs(view.actions) do
		table.insert(lines, "[" .. action.key .. "] " .. action.label)
	end
	table.insert(lines, "")
	table.insert(lines, ":q leaves this waiting; it returns when you open the chat.")
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].filetype = "markdown"
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	for _, action in ipairs(view.actions) do
		-- Only the step on screen may answer; keys from an earlier step do nothing.
		vim.keymap.set("n", action.key, function()
			if current() then
				action.run(respond, show_request)
			end
		end, { buffer = buf, nowait = true, desc = "Claude: " .. action.label })
	end
	request_buf = buf
	set_prompt_window(buf, " " .. view.title .. " · press a number to answer ")
	vim.api.nvim_set_current_win(prompt_win)
	vim.api.nvim_win_set_cursor(prompt_win, { 1, 0 })
	vim.cmd.stopinsert()
end

local function clear_requests()
	for _, request in ipairs(state.requests) do
		request.resolved = true
	end
	state.requests = {}
	show_request()
end

local function prompt_text()
	if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
		return ""
	end
	return table.concat(vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false), "\n")
end

-- An unsent chat has no session ID yet, so its draft belongs to its directory.
local function new_chat_draft(cwd)
	return "new" .. cwd
end

local function draft_key()
	return state.session_id or new_chat_draft(state.cwd or vim.fn.getcwd())
end

local function draft_file(key)
	return draft_dir .. "/" .. key:gsub("[^%w-]", "-") .. ".md"
end

-- A draft on disk is saved, so :qa does not stop for the prompt.
local function load_draft(key)
	local file = draft_file(key)
	local lines = vim.fn.filereadable(file) == 1 and vim.fn.readfile(file) or { "" }
	vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, lines)
	vim.bo[prompt_buf].modified = false
end

local function save_draft()
	if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
		return
	end
	local file = draft_file(draft_key())
	if prompt_text():match("%S") then
		vim.fn.mkdir(draft_dir, "p")
		vim.fn.writefile(vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false), file)
	else
		os.remove(file)
	end
	vim.bo[prompt_buf].modified = false
end

local function finish(status, err)
	if state.started then
		state.elapsed = math.floor((vim.uv.hrtime() - state.started) / 1e9)
	end
	state.started, state.interrupting, state.live = nil, nil, nil
	state.busy, state.status, state.error = false, status, err
	stop_timer()
	clear_requests()
	schedule_render()
end

local function fail(err)
	-- A prompt Claude never acknowledged goes back to the prompt buffer instead of being lost.
	if state.pending_prompt and prompt_text() == "" then
		vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, vim.split(state.pending_prompt, "\n", { plain = true }))
		save_draft()
	end
	-- Subagents run inside the process, so they ended with it.
	state.ready, state.pending_prompt, state.agents = false, nil, {}
	finish("Error", err)
	notify(err, vim.log.levels.ERROR)
end

local function on_result(message)
	if message.subtype == "success" and not message.is_error then
		finish("Done")
		local sound = M.config.done_sound
		if sound and vim.fn.filereadable(sound) == 1 and vim.fn.executable("mpv") == 1 then
			vim.fn.jobstart({ "mpv", "--no-video", "--really-quiet", sound }, { detach = true })
		end
	elseif state.interrupting then
		finish("Interrupted")
	else
		local err = message.result
		if message.errors and #message.errors > 0 then
			err = table.concat(message.errors, "\n")
		end
		finish("Error", err or message.subtype)
		notify(err or message.subtype, vim.log.levels.ERROR)
	end
end

local function start_turn()
	state.busy, state.status, state.error = true, "Running", nil
	state.started = vim.uv.hrtime()
	timer = vim.uv.new_timer()
	timer:start(0, 1000, vim.schedule_wrap(title))
end

local function replayed_text(content)
	if type(content) == "string" then
		return content
	end
	local parts = {}
	for _, block in ipairs(content or {}) do
		if block.type == "text" then
			table.insert(parts, block.text)
		end
	end
	return table.concat(parts, "\n")
end

local function on_message(message)
	if message.parent_tool_use_id then
		return -- Subagent traffic; the Agent tool line summarises it.
	end
	if message.type == "system" then
		if message.subtype == "init" then
			if not state.session_id then
				-- The new chat's draft is saved under its session from now on.
				os.remove(draft_file(draft_key()))
			end
			state.session_id, state.model = message.session_id, message.model
			state.mode, state.cwd = message.permissionMode, message.cwd
		elseif message.subtype == "status" then
			state.mode = message.permissionMode or state.mode
		elseif message.subtype == "bridge_state" then
			state.bridge = message.state
		elseif message.subtype == "background_tasks_changed" then
			-- The full list of running background tasks. Background shells are left out:
			-- the popup is for subagents ("local_agent", and any other kind of agent).
			local activities = {}
			for _, agent in ipairs(state.agents) do
				activities[agent.id] = agent.activity
			end
			state.agents = {}
			for _, task in ipairs(message.tasks or {}) do
				if (task.task_type or ""):match("agent$") then
					table.insert(state.agents, {
						id = task.task_id,
						description = task.description,
						activity = activities[task.task_id],
					})
				end
			end
		elseif message.subtype == "task_progress" then
			-- Describes the subagent's latest step, such as the command it is running.
			for _, agent in ipairs(state.agents) do
				if agent.id == message.task_id then
					agent.activity = message.description
				end
			end
		elseif type(message.content) == "string" and message.subtype ~= "away_summary" and message.subtype ~= "local_command" then
			-- Notices such as a safety fallback matter; the "while you were away" recap does not.
			-- Stored slash-command output is hidden on resume, like the command itself.
			add({ kind = "notice", text = message.content })
		end
	elseif message.type == "stream_event" then
		local event = message.event
		if event.type == "content_block_start" and event.content_block.type == "text" then
			state.live = add({ kind = "assistant", text = "" })
		elseif event.type == "content_block_delta" and event.delta.type == "text_delta" and state.live then
			state.live.text = state.live.text .. event.delta.text
		end
	elseif message.type == "assistant" then
		local usage = message.message.usage
		-- Slash-command output arrives from a "<synthetic>" model with zero usage.
		if usage and message.message.model ~= "<synthetic>" then
			state.context_tokens = (usage.input_tokens or 0)
				+ (usage.cache_read_input_tokens or 0)
				+ (usage.cache_creation_input_tokens or 0)
		end
		for _, block in ipairs(message.message.content or {}) do
			if block.type == "text" then
				-- The finished block is authoritative; it replaces what was streamed.
				if state.live then
					state.live.text, state.live = block.text, nil
				else
					add({ kind = "assistant", text = block.text })
				end
			elseif block.type == "tool_use" and block.name == "ExitPlanMode" then
				add({ kind = "plan", text = block.input.plan or "" })
			elseif block.type == "tool_use" then
				local input = block.input or {}
				state.tools[block.id] = add({
					kind = "tool",
					text = describe_tool(block),
					-- Claude's own short description reads better in the margin than a command.
					note = type(input.description) == "string" and block.name .. " " .. input.description or nil,
					status = "running",
				})
			end
		end
	elseif message.type == "user" and message.isReplay then
		-- Claude echoes every prompt it starts, including ones sent through Remote Control.
		local text = replayed_text(message.message.content)
		local own = text == state.pending_prompt
		if own then
			state.pending_prompt = nil
		elseif not state.started then
			start_turn()
		end
		add({ kind = "user", text = text, remote = not own })
	elseif message.type == "control_cancel_request" then
		-- Answered elsewhere, for example on the phone through Remote Control.
		for i, request in ipairs(state.requests) do
			if request.request_id == message.request_id then
				request.resolved = true
				table.remove(state.requests, i)
				show_request()
				break
			end
		end
	elseif message.type == "user" and type(message.message.content) == "table" then
		for _, block in ipairs(message.message.content) do
			local tool = block.type == "tool_result" and state.tools[block.tool_use_id]
			if tool then
				tool.status = block.is_error and "error" or "done"
			end
		end
	elseif message.type == "rate_limit_event" then
		local windows = (message.rate_limit_info or {}).unifiedWindows or {}
		local window = windows.five_hour
		if window then
			state.five_hour = math.floor(window.utilization * 100 + 0.5)
		end
	elseif message.type == "result" then
		local usage = (message.modelUsage or {})[state.model]
		state.context_window = usage and usage.contextWindow or state.context_window
		on_result(message)
		return
	end
	schedule_render()
end

local function on_request(message)
	if message.request.subtype ~= "can_use_tool" then
		process:reject(message.request_id, "Neovim does not support " .. message.request.subtype)
		notify("request not supported: " .. message.request.subtype, vim.log.levels.ERROR)
		return
	end
	table.insert(state.requests, message)
	if #state.requests > 1 then
		title()
		return
	end
	if not valid(prompt_win) and M.config.desktop_notify ~= "" and vim.fn.executable(M.config.desktop_notify) == 1 then
		vim.system({ M.config.desktop_notify, "--app-name=Neovim", "Claude needs your response", "Open the chat to answer." })
	end
	show_request()
end

-- Reconnecting after a crash resumes the same session and keeps the history already shown.
local function start_session(resume_id)
	if process then
		process:stop()
	end
	clear_requests()
	if not resume_id then
		state.entries, state.tools, state.session_id, state.title = {}, {}, nil, nil
		state.model, state.effort, state.context_tokens, state.context_window = nil, nil, nil, nil
		state.cwd = vim.fn.getcwd()
	end
	state.error, state.live, state.ready, state.elapsed = nil, nil, false, 0
	-- A new process has no subagents running, even when resuming a session that had some.
	state.pending_prompt, state.remote_url, state.bridge, state.agents = nil, nil, nil, {}
	state.busy, state.status = true, "Starting"
	local args = {
		"-p",
		"--input-format",
		"stream-json",
		"--output-format",
		"stream-json",
		"--verbose",
		"--include-partial-messages",
		"--permission-prompt-tool",
		"stdio",
		"--replay-user-messages",
	}
	if resume_id then
		vim.list_extend(args, { "--resume", resume_id })
	end
	local current
	local function mine(handler)
		return function(...)
			if process == current then
				handler(...)
			end
		end
	end
	current = require("custom.claude.process").new(M.config.command, { cwd = state.cwd, args = args }, {
		message = mine(on_message),
		request = mine(on_request),
		exit = mine(fail),
	})
	process = current
	render()
	local err = process:start()
	if err then
		fail(err)
		return
	end
	process:control("initialize", {}, function(response, init_err)
		if process ~= current then
			return
		end
		if init_err then
			fail(init_err)
			return
		end
		state.models, state.mode, state.commands = response.models, response.current_permission_mode, response.commands
		state.ready, state.busy, state.status = true, false, "Ready"
		render()
		-- Remote Control is on by default, for every new process; <leader>at turns it off for this chat.
		M.remote()
	end)
end

local function remember_views()
	if valid(history_win) and vim.api.nvim_win_get_buf(history_win) == history_buf then
		history_view = vim.api.nvim_win_call(history_win, vim.fn.winsaveview)
	end
	if valid(prompt_win) and vim.api.nvim_win_get_buf(prompt_win) == prompt_buf then
		prompt_view = vim.api.nvim_win_call(prompt_win, vim.fn.winsaveview)
	end
end

local function restore_views()
	if valid(history_win) and history_view then
		vim.api.nvim_win_call(history_win, function()
			vim.fn.winrestview(history_view)
		end)
	end
	if valid(prompt_win) and prompt_view and vim.api.nvim_win_get_buf(prompt_win) == prompt_buf then
		vim.api.nvim_win_call(prompt_win, function()
			vim.fn.winrestview(prompt_view)
		end)
	end
end

-- When :q closes one Claude window, its sibling becomes the code window.
-- Let the original :q finish normally instead of mapping or replacing the command.
local function leave_view(keep, restore_buffer, quitting)
	changing_layout = true
	remember_views()
	local old_history, old_prompt = history_win, prompt_win
	history_win, prompt_win = nil, nil
	show_agents() -- Closes the popup before the window it is anchored to.
	if valid(keep) then
		if restore_buffer then
			local buf = return_state and return_state.buf
			if not buf or not vim.api.nvim_buf_is_valid(buf) then
				buf = vim.api.nvim_create_buf(true, false)
			end
			vim.api.nvim_win_set_buf(keep, buf)
		end
		if return_state then
			for option, value in pairs(return_state.options) do
				vim.wo[keep][option] = value
			end
			if restore_buffer then
				vim.api.nvim_win_call(keep, function()
					vim.fn.winrestview(return_state.view)
				end)
			end
		end
	end
	for _, win in ipairs({ old_prompt, old_history }) do
		if valid(win) and win ~= keep and win ~= quitting then
			vim.api.nvim_win_close(win, true)
		end
	end
	if not quitting and valid(keep) then
		vim.api.nvim_set_current_win(keep)
	end
	changing_layout = false
end

function M.hide()
	if not history_win and not prompt_win then
		return
	end
	local keep = valid(history_win) and history_win or prompt_win
	leave_view(keep, true)
end

function M.is_buffer(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	return buf == history_buf or buf == prompt_buf or buf == request_buf
end

local function copilot_context()
	local in_prompt = vim.api.nvim_get_current_buf() == prompt_buf
	if not in_prompt or #state.entries == 0 or not vim.api.nvim_buf_is_valid(history_buf) then
		return nil
	end
	-- Copilot's prompt is small, and the latest exchange matters most.
	local history = table.concat(vim.api.nvim_buf_get_lines(history_buf, 0, -1, false), "\n")
	return history:sub(-6000)
end

local chat_keymaps = {
	{ "<leader>as", "send", "send prompt" },
	{ "<leader>am", "models", "model, effort, and permission mode" },
	{ "<leader>at", "remote", "toggle Remote Control" },
	{ "<leader>ax", "interrupt", "interrupt turn" },
	{ "<leader>ac", "commands", "slash commands" },
	{ "<leader>af", "files", "mention files / directories" },
}

local function show()
	if valid(prompt_win) and valid(history_win) then
		vim.api.nvim_set_current_win(prompt_win)
		return
	end
	M.hide()
	changing_layout = true
	for _, kind in ipairs({ "history", "prompt" }) do
		local buf = kind == "history" and history_buf or prompt_buf
		if not buf or not vim.api.nvim_buf_is_valid(buf) then
			-- Keep history as a scratch buffer, but use a normal buffer for the
			-- prompt so Copilot can attach to it without making it file-backed.
			local scratch = kind == "history"
			buf = vim.api.nvim_create_buf(true, scratch)
			vim.bo[buf].bufhidden = "hide"
			if not scratch then
				vim.bo[buf].swapfile = false
			end
			-- Named before the filetype is set: render-markdown decides by name, on FileType,
			-- to render only the history.
			vim.api.nvim_buf_set_name(buf, "claude://" .. kind)
			vim.bo[buf].filetype = "markdown"
			-- Chat keys exist only in the chat, so they cannot fire from code by accident.
			for _, entry in ipairs(chat_keymaps) do
				vim.keymap.set("n", entry[1], function()
					M[entry[2]]()
				end, { buffer = buf, desc = "Claude: " .. entry[3] })
			end
			if kind == "history" then
				history_buf = buf
			else
				prompt_buf = buf
				load_draft(draft_key())
				-- Plugins load after setup(), so Copilot is reachable only from here.
				require("custom.claude.copilot_context").provide(copilot_context)
				vim.api.nvim_create_autocmd({ "BufLeave", "InsertLeave", "TextChanged" }, {
					buffer = buf,
					callback = save_draft,
				})
			end
		end
	end
	local current = vim.api.nvim_get_current_win()
	if vim.api.nvim_win_get_config(current).relative ~= "" then
		current = vim.fn.win_getid(vim.fn.winnr("#"))
		vim.api.nvim_set_current_win(current)
	end
	if not M.is_buffer(vim.api.nvim_win_get_buf(current)) then
		return_state = {
			buf = vim.api.nvim_win_get_buf(current),
			view = vim.fn.winsaveview(),
			options = { winbar = vim.wo.winbar, wrap = vim.wo.wrap, winfixheight = vim.wo.winfixheight },
		}
	end
	history_win = current
	vim.api.nvim_win_set_buf(history_win, history_buf)
	reading.attach(history_win)
	vim.cmd("belowright " .. M.config.prompt_height .. "split")
	prompt_win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(prompt_win, prompt_buf)
	vim.wo[prompt_win].winbar = " Prompt · <leader>as send "
	vim.wo[prompt_win].winfixheight = true
	vim.wo[history_win].wrap, vim.wo[prompt_win].wrap = true, true
	changing_layout = false
	render()
	restore_views()
	show_request()
end

function M.open()
	show()
	if not process then
		start_session()
	elseif not state.ready and not state.busy then
		start_session(state.session_id)
	end
end

-- Drafts and reading positions are kept per conversation.
local function switch_draft(target)
	local current = draft_key()
	if target == current then
		return
	end
	remember_views()
	save_draft()
	views[current] = { history = history_view, prompt = prompt_view }
	load_draft(target)
	local view = views[target] or {}
	views[target] = nil
	history_view, prompt_view = view.history, view.prompt
end

function M.new()
	if state.started then
		notify("Finish or interrupt the current turn first")
		return
	end
	show()
	switch_draft(new_chat_draft(vim.fn.getcwd()))
	start_session()
end

-- A failed resume leaves the current conversation untouched.
function M.resume(id)
	if state.started then
		notify("Finish or interrupt the current turn first")
		return
	end
	local session, err = sessions.read(id)
	if not session then
		notify(err, vim.log.levels.ERROR)
		return
	end
	if not session.cwd or vim.fn.isdirectory(session.cwd) == 0 then
		notify("The session's directory no longer exists: " .. tostring(session.cwd), vim.log.levels.ERROR)
		return
	end
	local pid = sessions.running(id, process and process:pid())
	if pid then
		notify("This session is open in another Claude process (pid " .. pid .. "); close it there first", vim.log.levels.WARN)
		return
	end
	show()
	switch_draft(id)
	state.entries, state.tools, state.live = {}, {}, nil
	state.session_id, state.title, state.cwd = id, session.title, session.cwd
	state.model, state.effort, state.context_tokens, state.context_window = session.model, session.effort, nil, nil
	-- Stored entries have the same shape as live messages, except typed prompts.
	for _, entry in ipairs(session.entries) do
		local prompt = sessions.prompt_text(entry)
		if prompt then
			add({ kind = "user", text = prompt })
		else
			on_message(entry)
		end
	end
	start_session(id)
	restore_views()
end

function M.sessions(all)
	if state.started then
		notify("Finish or interrupt the current turn first")
		return
	end
	local found = sessions.list(not all and vim.fn.getcwd() or nil)
	if #found == 0 then
		notify("No saved sessions here. :ClaudeSessions! searches all projects.")
		return
	end
	local actions = require("telescope.actions")
	require("telescope.pickers")
		.new({}, {
			prompt_title = all and "Claude sessions · all projects" or "Claude sessions · current directory",
			finder = require("telescope.finders").new_table({
				results = found,
				entry_maker = function(session)
					local label = os.date("%Y-%m-%d %H:%M", session.updated) .. "  " .. session.title:gsub("%c", " ")
					if all then
						label = label .. "  [" .. (session.cwd or "?") .. "]"
					end
					return { value = session, display = label, ordinal = label }
				end,
			}),
			sorter = require("telescope.config").values.generic_sorter({}),
			attach_mappings = function(buf)
				actions.select_default:replace(function()
					local entry = require("telescope.actions.state").get_selected_entry()
					actions.close(buf)
					if entry then
						M.resume(entry.value.id)
					end
				end)
				return true
			end,
		})
		:find()
end

function M.bookmark()
	if not M.is_buffer() then
		return nil
	end
	local name = state.title
	for _, entry in ipairs(state.entries) do
		if not name and entry.kind == "user" then
			name = entry.text:match("[^\n]+")
		end
	end
	if not state.session_id or not name then
		notify("Send a message before bookmarking", vim.log.levels.WARN)
		return nil
	end
	return { value = "claude://" .. state.session_id, context = { title = name } }
end

function M.select_bookmark(id)
	if id == state.session_id then
		M.open()
	else
		M.resume(id)
	end
end

local function change(subtype, fields, apply)
	process:control(subtype, fields, function(response, err)
		if err then
			notify(err, vim.log.levels.ERROR)
			return
		end
		apply(response)
		title()
	end)
end

local function current_model()
	for _, model in ipairs(state.models or {}) do
		if model.resolvedModel == state.model or (not state.model and model.value == "default") then
			return model
		end
	end
end

-- One menu for the settings Claude lets a session change: model, effort, and permission mode.
-- Remote Control is toggled often, so it has its own key besides the settings menu.
function M.remote()
	if not state.ready then
		notify("Wait until the chat is ready")
		M.open()
		return
	end
	local enable = not state.remote_url
	change("remote_control", { enabled = enable }, function(response)
		state.remote_url = enable and response.session_url or nil
		local text = enable and "Remote Control on: " .. tostring(response.session_url) or "Remote Control off"
		add({ kind = "notice", text = text })
		notify(text)
		schedule_render()
	end)
end

function M.models()
	if not state.ready then
		notify("Wait until the chat is ready")
		M.open()
		return
	end
	local settings = {
		{
			label = "Model: " .. model_name(),
			pick = function()
				vim.ui.select(state.models or {}, {
					prompt = "Claude model",
					format_item = function(model)
						return model.displayName .. (model.description and " — " .. model.description or "")
					end,
				}, function(model)
					if model then
						change("set_model", { model = model.value }, function()
							state.model = model.resolvedModel
							notify("Model: " .. model_name())
						end)
					end
				end)
			end,
		},
		{
			label = "Effort: " .. (state.effort or "default effort"),
			pick = function()
				local levels = (current_model() or {}).supportedEffortLevels
				if not levels then
					notify("This model has no effort setting")
					return
				end
				vim.ui.select(levels, { prompt = "Reasoning effort" }, function(level)
					if level then
						change("apply_flag_settings", { settings = { effortLevel = level } }, function()
							state.effort = level
							notify("Effort: " .. level)
						end)
					end
				end)
			end,
		},
		{
			label = "Permission mode: " .. (mode_names[state.mode] or state.mode or "unknown"),
			pick = function()
				vim.ui.select(selectable_modes, {
					prompt = "Permission mode",
					format_item = function(mode)
						return mode_names[mode]
					end,
				}, function(mode)
					if mode then
						change("set_permission_mode", { mode = mode }, function(response)
							state.mode = response.mode or mode
							notify("Permission mode: " .. mode_names[state.mode])
						end)
					end
				end)
			end,
		},
		{
			label = "Remote Control: " .. (state.remote_url and "on" or "off"),
			pick = M.remote,
		},
	}
	vim.ui.select(settings, {
		prompt = "Claude settings",
		format_item = function(setting)
			return setting.label
		end,
	}, function(setting)
		if setting then
			setting.pick()
		end
	end)
end

-- Starts a turn; prompts and slash commands both arrive as user messages.
local function send_text(text)
	show()
	local sent = process:send({
		type = "user",
		message = { role = "user", content = text },
		parent_tool_use_id = vim.NIL,
		session_id = state.session_id or "",
	})
	if not sent then
		fail("Could not send the prompt to Claude")
		return false
	end
	-- The user entry is added when Claude echoes the prompt back (see isReplay).
	state.pending_prompt = text
	start_turn()
	render()
	return true
end

function M.send()
	if state.busy then
		notify("A turn or session start is already in progress")
		return
	end
	local text = prompt_text()
	if not text:match("%S") then
		M.open()
		return
	end
	if not state.ready then
		notify("Reconnecting; send again when the chat is ready", vim.log.levels.WARN)
		M.open()
		return
	end
	if send_text(text) then
		vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, { "" })
		save_draft()
	end
end

local function can_run_command()
	if state.started then
		notify("Finish or interrupt the current turn first")
		return false
	end
	if not state.ready then
		notify("Wait until the chat is ready")
		M.open()
		return false
	end
	return true
end

-- A command without an argument hint runs at once; otherwise its argument is asked for.
-- Sending bypasses the prompt buffer, so the draft is kept.
local function run_command(command)
	local text = "/" .. command.name
	local hint = command.argumentHint or ""
	if hint == "" then
		send_text(text)
		return
	end
	vim.ui.input({ prompt = text .. " " .. hint .. " " }, function(argument)
		if argument and can_run_command() then
			send_text(argument:match("%S") and text .. " " .. argument or text)
		end
	end)
end

function M.commands()
	if not can_run_command() then
		return
	end
	local found = {}
	for _, command in ipairs(state.commands or {}) do
		if not hidden_commands[command.name] and not command.name:match("^__") then
			table.insert(found, command)
		end
	end
	table.sort(found, function(a, b)
		return a.name < b.name
	end)
	local actions = require("telescope.actions")
	require("telescope.pickers")
		.new({}, {
			prompt_title = "Claude commands",
			finder = require("telescope.finders").new_table({
				results = found,
				entry_maker = function(command)
					local hint = command.argumentHint or ""
					local label = "/" .. command.name .. (hint ~= "" and " " .. hint or "")
					if command.description and command.description ~= "" then
						label = label .. "  — " .. command.description
					end
					label = label:gsub("%c", " ")
					local aliases = #(command.aliases or {}) > 0 and " /" .. table.concat(command.aliases, " /") or ""
					return { value = command, display = label, ordinal = label .. aliases }
				end,
			}),
			sorter = require("telescope.config").values.generic_sorter({}),
			attach_mappings = function(buf)
				actions.select_default:replace(function()
					local entry = require("telescope.actions.state").get_selected_entry()
					actions.close(buf)
					if entry and can_run_command() then
						run_command(entry.value)
					end
				end)
				return true
			end,
		})
		:find()
end

-- Claude Code attaches the contents of each @path mention (a directory gives its listing).
-- Quoting keeps a path with spaces in one mention.
local function mention(path)
	if path:match("^[%w._/-]+$") then
		return "@" .. path
	end
	return '@"' .. path .. '"'
end

-- Mentions go in at the cursor in the prompt, or at the end of the draft from elsewhere.
-- Editing the draft does not touch a running turn, so this works during one.
function M.files()
	if not valid(prompt_win) then
		M.open()
	end
	local at
	if vim.api.nvim_get_current_win() == prompt_win and vim.api.nvim_get_current_buf() == prompt_buf then
		local row, col = unpack(vim.api.nvim_win_get_cursor(prompt_win))
		local line = vim.api.nvim_buf_get_lines(prompt_buf, row - 1, row, false)[1]
		-- After the character under the cursor, like `a`.
		at = { row - 1, col + #vim.fn.strcharpart(line:sub(col + 1), 0, 1) }
	end
	local cwd = state.cwd
	vim.system({ "rg", "--files", "--hidden", "-g", "!.git", "-0" }, { cwd = cwd }, function(result)
		vim.schedule(function()
			if result.code > 1 then
				notify(result.stderr, vim.log.levels.ERROR)
				return
			end
			local paths, seen = {}, {}
			for path in result.stdout:gmatch("[^%z]+") do
				table.insert(paths, path)
				local directory = vim.fs.dirname(path)
				while directory and directory ~= "." and not seen[directory] do
					table.insert(paths, directory .. "/")
					seen[directory] = true
					directory = vim.fs.dirname(directory)
				end
			end
			table.sort(paths)
			local actions = require("telescope.actions")
			local action_state = require("telescope.actions.state")
			require("telescope.pickers")
				.new({}, {
					prompt_title = "Claude files / directories · Tab select · Enter mention",
					finder = require("telescope.finders").new_table({ results = paths }),
					sorter = require("telescope.config").values.generic_sorter({}),
					attach_mappings = function(buf)
						actions.select_default:replace(function()
							local selections = action_state.get_current_picker(buf):get_multi_selection()
							if #selections == 0 then
								selections = { action_state.get_selected_entry() }
							end
							actions.close(buf)
							if state.cwd ~= cwd or not vim.api.nvim_buf_is_valid(prompt_buf) then
								notify("The chat changed; select files again")
								return
							end
							local mentions = {}
							for _, entry in ipairs(selections) do
								table.insert(mentions, mention(entry.value))
							end
							if not at then
								local last = vim.api.nvim_buf_line_count(prompt_buf) - 1
								at = { last, #vim.api.nvim_buf_get_lines(prompt_buf, last, last + 1, false)[1] }
							end
							local line = vim.api.nvim_buf_get_lines(prompt_buf, at[1], at[1] + 1, false)[1] or ""
							local text = table.concat(mentions, " ")
							if line:sub(at[2], at[2]):match("%S") then
								text = " " .. text
							end
							if not line:sub(at[2] + 1, at[2] + 1):match("%s") then
								text = text .. " "
							end
							vim.api.nvim_buf_set_text(prompt_buf, at[1], at[2], at[1], at[2], { text })
							if valid(prompt_win) and vim.api.nvim_win_get_buf(prompt_win) == prompt_buf then
								vim.api.nvim_set_current_win(prompt_win)
								vim.api.nvim_win_set_cursor(prompt_win, { at[1] + 1, at[2] + #text - 1 })
							end
						end)
						return true
					end,
				})
				:find()
		end)
	end)
end

function M.interrupt()
	if not state.started then
		notify("No running turn to interrupt")
		return
	end
	state.interrupting = true
	process:control("interrupt", {}, function(_, err)
		if err then
			notify(err, vim.log.levels.ERROR)
		end
	end)
end

function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", M.config, opts or {})
	vim.api.nvim_create_user_command("ClaudeNew", M.new, { desc = "Claude: new chat" })
	vim.api.nvim_create_user_command("ClaudeSend", M.send, { desc = "Claude: send prompt" })
	vim.api.nvim_create_user_command("ClaudeInterrupt", M.interrupt, { desc = "Claude: interrupt turn" })
	vim.api.nvim_create_user_command("ClaudeModel", M.models, { desc = "Claude: model, effort, and permission mode" })
	vim.api.nvim_create_user_command("ClaudeRemote", M.remote, { desc = "Claude: toggle Remote Control" })
	vim.api.nvim_create_user_command("ClaudeCommands", M.commands, { desc = "Claude: slash commands" })
	vim.api.nvim_create_user_command("ClaudeFiles", M.files, { desc = "Claude: mention files / directories" })
	vim.api.nvim_create_user_command("ClaudeSessions", function(args)
		M.sessions(args.bang)
	end, { bang = true, desc = "Claude: resume a session" })
	vim.api.nvim_create_user_command("ClaudeResume", function(args)
		M.resume(args.args)
	end, { nargs = 1, desc = "Claude: resume a session by id" })
	vim.keymap.set("n", "<leader>ana", M.new, { desc = "Claude: new chat" })
	vim.keymap.set("n", "<leader>ara", function()
		M.sessions(false)
	end, { desc = "Claude: resume session" })
	local group = vim.api.nvim_create_augroup("CustomClaude", { clear = true })
	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = group,
		callback = function()
			save_draft()
			stop_timer()
			if process then
				process:stop()
			end
		end,
	})
	-- The prose column and the margin notes depend on the history window's width.
	vim.api.nvim_create_autocmd("WinResized", {
		group = group,
		callback = function()
			if vim.tbl_contains(vim.v.event.windows, history_win) then
				schedule_render()
			end
		end,
	})
	vim.api.nvim_create_autocmd("QuitPre", {
		group = group,
		callback = function()
			if changing_layout then
				return
			end
			local win = vim.api.nvim_get_current_win()
			if win ~= history_win and win ~= prompt_win then
				return
			end
			local sibling = win == prompt_win and history_win or prompt_win
			if valid(sibling) then
				leave_view(sibling, true, win)
			end
		end,
	})
	vim.api.nvim_create_autocmd("BufEnter", {
		group = group,
		callback = function(args)
			if changing_layout then
				return
			end
			local win = vim.api.nvim_get_current_win()
			if (win == history_win or win == prompt_win) and not M.is_buffer(args.buf) then
				-- Telescope, :buffer, and ordinary file navigation replace the whole chat view.
				leave_view(win, false)
			elseif not history_win and not prompt_win and M.is_buffer(args.buf) then
				vim.schedule(function()
					if vim.api.nvim_get_current_buf() == args.buf and not history_win then
						M.open()
					end
				end)
			end
		end,
	})
	vim.api.nvim_create_autocmd("BufLeave", {
		group = group,
		callback = function(args)
			if not changing_layout and M.is_buffer(args.buf) then
				remember_views()
			end
		end,
	})
	vim.api.nvim_create_autocmd("WinClosed", {
		group = group,
		callback = function(args)
			if changing_layout then
				return
			end
			local closed = tonumber(args.match)
			if closed == history_win or closed == prompt_win then
				vim.schedule(function()
					if closed == history_win or closed == prompt_win then
						M.hide()
					end
				end)
			end
		end,
	})
end

return M
