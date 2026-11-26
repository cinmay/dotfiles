-- Debug a .NET project the way `dotnet run` starts it: build the project, then
-- launch its DLL from the project folder with the environment from its
-- launch profile (Properties/launchSettings.json). netcoredbg reads neither the
-- project nor the launch profile, so this fills them in before the session
-- starts. Build errors go to the quickfix list.
local M = {}

local function relative(path)
	return vim.fn.fnamemodify(path, ":.")
end

-- Asks only when there is a real choice.
local function choose(items, prompt, on_choice)
	if #items == 1 then
		on_choice(items[1])
		return
	end
	vim.ui.select(items, { prompt = prompt, format_item = relative }, function(choice)
		if choice then
			on_choice(choice)
		end
	end)
end

local function find_projects()
	local projects = vim.fs.find(function(name)
		return name:match("%.csproj$") ~= nil
	end, { path = vim.fn.getcwd(), type = "file", limit = math.huge })
	table.sort(projects)
	return projects
end

local function show_build_errors(output)
	local seen, lines = {}, {}
	-- MSBuild repeats every error in its summary.
	for _, line in ipairs(vim.split(output, "\n", { trimempty = true })) do
		if not seen[line] then
			seen[line] = true
			table.insert(lines, line)
		end
	end
	vim.fn.setqflist({}, " ", {
		title = "dotnet build",
		lines = lines,
		efm = "%f(%l\\,%c): %trror %m,%-G%.%#",
	})
	vim.cmd.copen()
	vim.notify("dotnet build failed", vim.log.levels.ERROR)
end

-- Calls on_built with the path of the built DLL.
local function build(project, on_built)
	vim.notify("Building " .. relative(project))
	local command = { "dotnet", "build", project, "-t:Build", "-getProperty:TargetPath" }
	vim.system(command, { text = true }, vim.schedule_wrap(function(result)
		if result.code ~= 0 then
			show_build_errors(result.stdout .. result.stderr)
			return
		end
		-- On success the property value is the only thing printed.
		local lines = vim.split(vim.trim(result.stdout), "\n")
		on_built(lines[#lines])
	end))
end

-- Calls on_profile with the launch profile, or nil when the project has none.
-- Like `dotnet run`, only profiles that start the project itself apply.
local function read_launch_profile(project_dir, on_profile)
	local file = io.open(vim.fs.joinpath(project_dir, "Properties", "launchSettings.json"))
	if not file then
		on_profile(nil)
		return
	end
	local text = file:read("a"):gsub("^\239\187\191", "") -- strip the UTF-8 BOM Visual Studio writes
	file:close()

	local ok, settings = pcall(vim.json.decode, text)
	local profiles = ok and type(settings.profiles) == "table" and settings.profiles or {}
	local names = vim.tbl_filter(function(name)
		return profiles[name].commandName == "Project"
	end, vim.tbl_keys(profiles))
	if #names == 0 then
		on_profile(nil)
		return
	end
	table.sort(names)
	-- Decoding loses the file order `dotnet run` picks the first profile by, so ask instead.
	choose(names, "Launch profile", function(name)
		on_profile(profiles[name])
	end)
end

local function environment(profile)
	if not profile then
		return nil
	end
	local env = vim.deepcopy(profile.environmentVariables or {})
	if profile.applicationUrl then
		env.ASPNETCORE_URLS = profile.applicationUrl
	end
	return env
end

-- nvim-dap's enrich_config hook: completes a launch configuration before the session starts.
function M.enrich_config(config, on_config)
	if config.request ~= "launch" then
		on_config(config)
		return
	end
	local projects = find_projects()
	if #projects == 0 then
		vim.notify("No .csproj under " .. vim.fn.getcwd(), vim.log.levels.ERROR)
		return
	end
	choose(projects, "Project to debug", function(project)
		build(project, function(dll)
			local project_dir = vim.fs.dirname(project)
			read_launch_profile(project_dir, function(profile)
				on_config(vim.tbl_extend("force", config, {
					program = dll,
					cwd = project_dir,
					env = environment(profile),
				}))
			end)
		end)
	end)
end

M.configurations = {
	{ type = "coreclr", name = "Launch project", request = "launch" },
	{
		type = "coreclr",
		name = "Attach to process",
		request = "attach",
		processId = function()
			return require("dap.utils").pick_process()
		end,
	},
}

return M
