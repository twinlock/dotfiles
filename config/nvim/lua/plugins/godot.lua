-- Godot: GDScript editing, plus debugging for both GDScript and C#.
--
-- GDScript's language server and debugger both live inside the Godot editor, so the
-- project has to be open there. C# completion comes from csharp.lua. C# debugging uses
-- netcoredbg, because Godot runs C# on regular .NET (CoreCLR) - the adapter in dap.lua
-- only speaks to Unity.
--
-- <leader>dG runs the project under the debugger for whichever language the current file
-- is. Each debugger only stops on breakpoints in its own language. <leader>dc in a C#
-- file also offers attaching to a game that's already running.

-- Mason only has an Intel build for macOS, which can't debug the arm64 .NET that Godot
-- runs on Apple Silicon. There, unzip netcoredbg-osx-arm64.zip from Samsung's GitHub
-- releases and put a launcher for it on PATH. Keep the folder together: the binary needs
-- the files beside it.
local is_apple_silicon = vim.uv.os_uname().sysname == "Darwin" and vim.uv.os_uname().machine == "arm64"

-- Folder holding project.godot, looking up from the given buffer (or cwd if it's unnamed)
local function godot_root(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr or 0)
	return vim.fs.root(name ~= "" and name or vim.uv.cwd(), "project.godot")
end

-- $GODOT4 wins, so machines with several versions can pick one
local function godot_bin()
	if vim.env.GODOT4 then
		return vim.env.GODOT4
	end
	local mac_app = "/Applications/Godot.app/Contents/MacOS/Godot"
	if vim.uv.fs_stat(mac_app) then
		return mac_app
	end
	local on_path = vim.fn.exepath("godot")
	return on_path ~= "" and on_path or nil
end

local function abort(message)
	vim.notify(message, vim.log.levels.ERROR, { title = "Godot debug" })
	return require("dap").ABORT
end

local function check_debugger()
	if vim.fn.executable("netcoredbg") == 1 then
		return true
	end
	abort(
		is_apple_silicon and "netcoredbg isn't on PATH. Get netcoredbg-osx-arm64.zip from github.com/Samsung/netcoredbg/releases"
			or "netcoredbg isn't installed. Run :MasonInstall netcoredbg"
	)
	return false
end

-- Builds the project, then hands back the Godot binary to launch. nvim-dap calls this
-- inside a coroutine, so waiting on the build doesn't freeze the UI.
local function build_and_get_godot()
	if not check_debugger() then
		return require("dap").ABORT
	end
	local root = godot_root()
	if not root then
		return abort("Not inside a Godot project (no project.godot above this file)")
	end
	-- name the project: dotnet refuses to guess when a .sln and .slnx sit side by side
	local project = vim.fn.glob(root .. "/*.csproj", false, true)[1]
	if not project then
		return abort("No .csproj in " .. root .. ". Add a C# script in Godot to create one.")
	end
	local godot = godot_bin()
	if not godot then
		return abort("Couldn't find Godot. Set $GODOT4 to its full path.")
	end

	vim.notify("Building...", vim.log.levels.INFO, { title = "Godot debug" })
	local co = assert(coroutine.running())
	vim.system(
		{ "dotnet", "build", project, "--nologo", "-v", "quiet", "-clp:NoSummary" },
		{ cwd = root, text = true },
		vim.schedule_wrap(function(result)
			coroutine.resume(co, result)
		end)
	)
	local result = coroutine.yield()
	if result.code ~= 0 then
		return abort("Build failed:\n" .. vim.trim(result.stdout .. result.stderr))
	end
	return godot
end

local launch = {
	type = "godot_cs",
	request = "launch",
	name = "Run Godot project",
	program = build_and_get_godot,
	args = function()
		return { "--path", godot_root() }
	end,
	cwd = godot_root,
}

local launch_gdscript = {
	type = "godot",
	request = "launch",
	name = "Run Godot project",
	project = godot_root,
	scene = "main",
}

local attach = {
	type = "godot_cs",
	request = "attach",
	name = "Attach to running Godot game",
	processId = function()
		if not check_debugger() then
			return require("dap").ABORT
		end
		return require("dap.utils").pick_process({ filter = "[Gg]odot" })
	end,
}

return {
	{
		"neovim/nvim-lspconfig",
		-- not a Mason package: nvim connects to the server in the open Godot editor
		opts = { servers = { gdscript = { mason = false } } },
	},
	{
		"nvim-treesitter/nvim-treesitter",
		opts = { ensure_installed = { "gdscript", "gdshader", "godot_resource" } },
	},
	{
		"mfussenegger/nvim-dap",
		optional = true,
		-- stylua: ignore
		keys = {
			{ "<leader>dG", function() require("dap").run(vim.bo.filetype == "gdscript" and launch_gdscript or launch) end, desc = "Debug Godot project" },
		},
		opts = function()
			local dap = require("dap")
			dap.adapters.godot_cs = {
				type = "executable",
				command = "netcoredbg",
				args = { "--interpreter=vscode" },
			}
			-- Godot's own debug server. Port is in Editor Settings > Network > Debug Adapter
			dap.adapters.godot = { type = "server", host = "127.0.0.1", port = 6006 }
			-- a provider rather than dap.configurations.cs, so these only show up in
			-- Godot projects
			dap.providers.configs["godot"] = function(bufnr)
				local filetype = vim.bo[bufnr].filetype
				if filetype == "gdscript" then
					return { launch_gdscript }
				elseif filetype == "cs" and godot_root(bufnr) then
					return { launch, attach }
				end
				return {}
			end
		end,
	},
	{
		"mason-org/mason.nvim",
		opts = { ensure_installed = is_apple_silicon and {} or { "netcoredbg" } },
	},
}
