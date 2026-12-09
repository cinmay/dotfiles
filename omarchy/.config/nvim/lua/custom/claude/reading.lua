-- Lays out the chat history like a printed page. A terminal has one font size, so the
-- hierarchy comes from space, colour, weight and rules instead:
--
-- - Prose sits in a column of comfortable line length (print aims for 45-90 characters).
-- - The speaker's name hangs in the left margin, as in a play script or an interview.
-- - Secondary notes (tool calls, link targets) sit in the right margin, as sidenotes.
--
-- Everything here is drawn on top of the buffer: the text stays plain Markdown, so yanking,
-- searching, Copilot's context and the tests see the conversation as it is.
local M = {}

-- Wide enough for "Claude", a relative line number and a gap before the text column.
M.label_width = 12
local note_gap = 4
local minimum_note_width = 16
local namespace = vim.api.nvim_create_namespace("custom.claude.reading")

local roles = {
	you = { label = "You", highlight = "ClaudeReadingYou" },
	claude = { label = "Claude", highlight = "ClaudeReadingClaude" },
	plan = { label = "Plan", highlight = "ClaudeReadingPlan" },
	error = { label = "Error", highlight = "ClaudeReadingError" },
}

-- Labels per history line, read by the statuscolumn on every redraw.
local labels = {}

local function define_highlights()
	-- Bold versions of the theme's own colours, so the labels follow theme switches.
	for name, source in pairs({
		ClaudeReadingYou = "DiagnosticInfo",
		ClaudeReadingClaude = "DiagnosticWarn",
		ClaudeReadingPlan = "DiagnosticHint",
		ClaudeReadingError = "DiagnosticError",
	}) do
		local color = vim.api.nvim_get_hl(0, { name = source, link = false })
		vim.api.nvim_set_hl(0, name, { fg = color.fg, bold = true })
	end
	vim.api.nvim_set_hl(0, "ClaudeReadingRule", { link = "WinSeparator", default = true })
	vim.api.nvim_set_hl(0, "ClaudeReadingDim", { link = "Comment", default = true })
	vim.api.nvim_set_hl(0, "ClaudeReadingNote", { link = "Comment", default = true })
end
define_highlights()
vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup("CustomClaudeReading", { clear = true }),
	callback = define_highlights,
})

-- A word that would start a Markdown block if it began a line (a list item, heading,
-- quote, table or setext underline) is kept on the line before it.
local block_starts = { "^[-+*]$", "^#+$", "^>", "^%d+[.)]$", "^|", "^[=-]+$", "^```", "^~~~" }

local function starts_block(word)
	for _, pattern in ipairs(block_starts) do
		if word:find(pattern) then
			return true
		end
	end
	return false
end

-- Rendering hides link targets, brackets, backticks and bold markers, so they take no width.
local function rendered_width(word)
	word = word:gsub("%]%b()", ""):gsub("[%[`]", ""):gsub("%*%*", ""):gsub("~~", "")
	return vim.fn.strdisplaywidth(word)
end

-- The first line keeps the line's own prefix; continuation lines stay inside the same
-- quote, or hang under the list item's text.
local function prefixes(line)
	local quote = line:match("^%s*>[>%s]*")
	if quote then
		return quote, quote
	end
	local item = line:match("^%s*[-+*] ") or line:match("^%s*%d+[.)] ")
	if item then
		return item, string.rep(" ", #item)
	end
	local indent = line:match("^%s*")
	return indent, indent
end

local function wrap_line(line, width)
	if vim.fn.strdisplaywidth(line) <= width then
		return { line }
	end
	local first, rest = prefixes(line)
	local out, current, used, empty = {}, first, vim.fn.strdisplaywidth(first), true
	for _, word in ipairs(vim.split(line:sub(#first + 1), " ", { trimempty = true })) do
		local word_width = rendered_width(word)
		if not empty and used + 1 + word_width > width and not starts_block(word) then
			table.insert(out, current)
			current, used = rest .. word, vim.fn.strdisplaywidth(rest) + word_width
		else
			current = current .. (empty and "" or " ") .. word
			used = used + (empty and 0 or 1) + word_width
		end
		empty = false
	end
	-- Two trailing spaces are a hard line break in Markdown.
	table.insert(out, current .. (line:find("  $") and "  " or ""))
	return out
end

-- The fence that opens a code block (``` or ~~~), if the line is one.
local function fence_marker(line)
	return line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
end

local function closes(marker, fence)
	return marker and marker:sub(1, 1) == fence:sub(1, 1) and #marker >= #fence
end

-- Neovim soft-wraps only at the window's edge, so prose is hard-wrapped here. Code blocks,
-- tables and headings keep their lines: like a wide figure in a book, they may run past the
-- text column into the margin. Markdown joins the wrapped lines again, so the text means the
-- same; only yanked text carries the line breaks.
function M.wrap(text, width)
	local out, fence = {}, nil
	for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
		local marker = fence_marker(line)
		if fence then
			if closes(marker, fence) then
				fence = nil
			end
			table.insert(out, line)
		elseif marker then
			fence = marker
			table.insert(out, line)
		elseif line:find("^%s*|") or line:find("^#") then
			table.insert(out, line)
		else
			vim.list_extend(out, wrap_line(line, width))
		end
	end
	return table.concat(out, "\n")
end

-- The text column: the configured reading width, or less in a narrow window.
function M.width(win, reading_width)
	if not win or not vim.api.nvim_win_is_valid(win) then
		return reading_width
	end
	return math.max(20, math.min(reading_width, vim.api.nvim_win_get_width(win) - M.label_width - 1))
end

-- Only for the history buffer in this window (:setlocal), so a code file opened in the
-- same window keeps its own number and sign columns.
function M.attach(win)
	vim.api.nvim_win_call(win, function()
		-- Also makes the statuscolumn redraw as the cursor moves, for its relative numbers.
		vim.opt_local.relativenumber = true
		vim.opt_local.numberwidth = M.label_width
		vim.opt_local.signcolumn = "no"
		vim.opt_local.foldcolumn = "0"
		vim.opt_local.colorcolumn = ""
		vim.opt_local.statuscolumn = "%!v:lua.require'custom.claude.reading'.statuscolumn()"
	end)
end

-- The speaker's label on the left, and the relative line number on the right as in code
-- windows, so counts for motions such as 5gss (read aloud) can be read off. Hidden lines
-- still count, as they do for the motion.
function M.statuscolumn()
	if vim.v.virtnum ~= 0 then
		return ""
	end
	local role = labels[vim.v.lnum]
	local label = role and "%#" .. roles[role].highlight .. "#" .. roles[role].label .. "%*" or ""
	local current = vim.v.relnum == 0
	local number = current and vim.go.number and vim.v.lnum or vim.v.relnum
	return label .. "%=%#" .. (current and "CursorLineNr" or "LineNr") .. "#" .. number .. " %*"
end

-- A sidenote goes beside its anchor, or on the first free line below it: one the text
-- column leaves room beside (wide code and tables run into the margin), and not taken by
-- an earlier note.
local function place_notes(buf, lines, page, note_col, note_width)
	table.sort(page.notes, function(a, b)
		return a.line < b.line
	end)
	local next_free = 1
	for _, note in ipairs(page.notes) do
		local line = math.max(note.line, next_free)
		while line <= #lines and rendered_width(lines[line]) > page.width do
			line = line + 1
		end
		if line > #lines then
			return
		end
		local text = note.text
		if vim.fn.strdisplaywidth(text) > note_width then
			text = vim.fn.strcharpart(text, 0, note_width - 1) .. "…"
		end
		vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, {
			virt_text = { { text, "ClaudeReadingNote" } },
			virt_text_win_col = note_col,
			priority = 200,
		})
		next_free = line + 1
	end
end

-- Link targets are hidden when the history is rendered; the margin shows where they go.
local function add_link_notes(lines, page)
	for index, line in ipairs(lines) do
		for target in line:gmatch("%]%((https?://[^)%s]+)%)") do
			table.insert(page.notes, { line = index, text = "↗ " .. target:gsub("^https?://", "") })
		end
	end
end

-- page: { width, labels = { [line] = role }, rules, hidden and dim = { [line] = true },
-- notes = { { line, text } } }, with 1-based line numbers into lines.
function M.decorate(buf, win, lines, page, margin_notes)
	labels = page.labels
	vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
	for line in pairs(page.rules) do
		-- Drawn over the "## You" heading, which stays in the buffer. A window column keeps the
		-- rule in place although the '##' is concealed.
		vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, {
			virt_text = { { string.rep("─", page.width), "ClaudeReadingRule" } },
			virt_text_win_col = 0,
			priority = 200,
		})
	end
	-- A heading belongs to the text below it, so it gets less space below than above: the
	-- blank line after it is hidden (render-markdown draws its border as a virtual line).
	local fence
	for index, line in ipairs(lines) do
		local marker = fence_marker(line)
		if fence then
			if closes(marker, fence) then
				fence = nil
			end
		elseif marker then
			fence = marker
		elseif line:find("^#+ ") and lines[index + 1] == "" then
			page.hidden[index + 1] = true
		end
	end
	for line in pairs(page.hidden) do
		vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, { conceal_lines = "" })
	end
	for line in pairs(page.dim) do
		vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, {
			end_col = #lines[line],
			hl_group = "ClaudeReadingDim",
			priority = 200,
		})
	end
	if not margin_notes or not win or not vim.api.nvim_win_is_valid(win) then
		return
	end
	local note_col = page.width + note_gap
	local note_width = vim.api.nvim_win_get_width(win) - M.label_width - note_col - 1
	if note_width < minimum_note_width then
		return -- No room for a margin; the notes are in the text column already.
	end
	add_link_notes(lines, page)
	place_notes(buf, lines, page, note_col, note_width)
end

return M
