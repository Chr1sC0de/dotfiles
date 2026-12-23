local util = require("agents.util")
local tandem = require("agents.tandem")

local M = {}
M._test = {}

-- Discover managed agents launched with Tandem environment and notification routing.
local AGENT_PREFIX = "nvim-opencode-td-"
local LIFECYCLE_SUBDIR = "libexec/opencode-herdr"
local ROUTE_SUBDIR = "opencode/herdr"
local SHELL_READY_ATTEMPTS = 40
local SHELL_READY_DELAY_MS = 100

local function herdr_binary()
	local configured = vim.env.HERDR_BIN_PATH
	if configured and configured ~= "" and vim.fn.executable(configured) == 1 then
		return configured
	end
	return "herdr"
end

local function state_dir()
	return util.join_path(vim.fn.stdpath("state"), ROUTE_SUBDIR)
end

local function executable_path(command)
	local path = vim.fn.exepath(command)
	local wrappers = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/../../libexec/opencode-herdr/"
	if path and vim.uv.fs_realpath(path) == vim.uv.fs_realpath(wrappers .. command) then
		for _, directory in ipairs(vim.split(vim.env.PATH or "", ":", { plain = true })) do
			local candidate = directory .. "/" .. command
			if vim.uv.fs_realpath(candidate) ~= vim.uv.fs_realpath(path) and vim.fn.executable(candidate) == 1 then
				return candidate
			end
		end
	end
	if path and path ~= "" then
		return path
	end
	return command
end

function M.opencode_workspace_id()
	return vim.env.HERDR_WORKSPACE_ID
end

function M.lifecycle_wrapper_dir()
	return util.join_path(vim.fn.stdpath("config"), LIFECYCLE_SUBDIR)
end

local function command_error(result)
	local message = util.trim_whitespace(result.stderr)
	if message == "" then
		message = util.trim_whitespace(result.stdout)
	end
	if message == "" then
		message = "exit code " .. tostring(result.code)
	end
	return message
end

local function run(args, opts)
	opts = opts or {}
	if M._test.run then
		M._test.run(args, opts)
		return
	end
	local argv = vim.list_extend({ herdr_binary() }, args)
	vim.system(
		argv,
		{ text = true, timeout = opts.timeout },
		vim.schedule_wrap(function(result)
			if result.code == 0 then
				if opts.on_success then
					opts.on_success(result)
				end
				return
			end

			if opts.on_error then
				opts.on_error(result, command_error(result))
			end
		end)
	)
end

function M.available()
	return vim.env.HERDR_ENV == "1"
		and vim.env.HERDR_WORKSPACE_ID ~= nil
		and vim.env.HERDR_WORKSPACE_ID ~= ""
		and vim.fn.executable(herdr_binary()) == 1
end

function M.agent_name(id, backend)
	local pid = tostring(vim.fn.getpid()):gsub("[^0-9]", "")
	local suffix = tostring(id):gsub("[^a-zA-Z0-9_-]", "-"):lower()
	return ((backend == "pi" and "nvim-pi-td-" or AGENT_PREFIX) .. pid .. "-" .. suffix):sub(1, 32)
end

function M.route_path(agent_name)
	return util.join_path(state_dir(), agent_name .. ".route")
end

local function route_lines(session)
	if not session or not session.herdr_route_path then
		return nil
	end
	if not session.hook_server or not session.hook_token or not session.id then
		return nil
	end

	-- The notification hook consumes the first three lines. Publish the editor
	-- in the same rename so a reattach can't leave the two routes out of sync.
	local lines = { session.hook_server, tostring(session.id), session.hook_token }
	if session.tandem_root then
		local status = tandem.status()
		if not status.connected or not status.editor then
			return nil, "Tandem is not ready. Check :TandemStatus and retry."
		end
		if status.root ~= session.tandem_root then
			return nil, "Attach this chat from Neovim in " .. session.tandem_root
		end
		vim.list_extend(lines, { status.editor, status.root })
	end

	return lines
end

local function publish_route(session, lines)
	vim.fn.mkdir(state_dir(), "p", 448)
	local temporary = session.herdr_route_path .. ".tmp." .. tostring(vim.fn.getpid())
	local ok, status = pcall(vim.fn.writefile, lines, temporary, "s")
	if not ok or status ~= 0 then
		pcall(vim.fn.delete, temporary)
		return false
	end
	pcall(vim.uv.fs_chmod, temporary, 384)
	if not vim.uv.fs_rename(temporary, session.herdr_route_path) then
		pcall(vim.fn.delete, temporary)
		return false
	end
	return true
end

function M.write_route(session)
	local lines, err = route_lines(session)
	if not lines then
		return false, err
	end
	return publish_route(session, lines)
end

function M.remove_route(session)
	if session and session.herdr_route_path then
		pcall(vim.fn.delete, session.herdr_route_path)
		pcall(vim.fn.delete, session.herdr_route_path .. ".launch.json")
	end
end

function M.write_launch_metadata(session)
	if not session.herdr_route_path or not session.herdr_pane_id or not session.tandem_env then
		return false
	end
	local path = session.herdr_route_path .. ".launch.json"
	local temporary = path .. ".tmp." .. tostring(vim.fn.getpid())
	local record = {
		backend = session.backend or "opencode",
		version = 1,
		name = session.herdr_agent_name,
		pane_id = session.herdr_pane_id,
		cwd = session.cwd,
		tandem_root = session.tandem_root or session.cwd,
		tandem_configured = true,
		tandem_route = true,
	}
	local ok, result = pcall(vim.fn.writefile, { vim.json.encode(record) }, temporary, "s")
	if not ok or result ~= 0 then
		pcall(vim.fn.delete, temporary)
		return false
	end
	pcall(vim.uv.fs_chmod, temporary, 384)
	if not vim.uv.fs_rename(temporary, path) then
		pcall(vim.fn.delete, temporary)
		return false
	end
	return true
end

function M.launch_metadata(agent)
	if type(agent.name) ~= "string" or not agent.name:match("^[a-z][a-z0-9_-]*$") then
		return nil
	end
	local path = M.route_path(agent.name) .. ".launch.json"
	local ok, lines = pcall(vim.fn.readfile, path)
	if not ok then
		return nil
	end
	local decoded, record = pcall(vim.json.decode, table.concat(lines, "\n"))
	if
		not decoded
		or type(record) ~= "table"
		or record.version ~= 1
		or (record.backend or "opencode") ~= (agent.agent or "opencode")
		or record.name ~= agent.name
		or record.pane_id ~= agent.pane_id
		or type(record.cwd) ~= "string"
		or type(record.tandem_root) ~= "string"
		or (agent.cwd and agent.cwd ~= record.cwd)
		or record.tandem_configured ~= true
	then
		return nil
	end
	return record
end

function M.get_agent(target, callback)
	run({ "agent", "get", target }, {
		timeout = 5000,
		on_error = function(_, message)
			callback(nil, message)
		end,
		on_success = function(result)
			local ok, response = pcall(vim.json.decode, result.stdout or "", { luanil = { object = true } })
			local agent = ok
					and type(response) == "table"
					and type(response.result) == "table"
					and response.result.agent
				or nil
			if type(agent) ~= "table" or not agent.pane_id then
				callback(nil, "invalid Herdr agent response")
				return
			end
			callback(agent)
		end,
	})
end

function M.prepare(session, agent_name)
	session.launch_mode = "herdr"
	session.launch_status = "starting"
	session.opencode_real_bin = executable_path("opencode")
	session.pi_real_bin = executable_path("pi")
	session.herdr_real_bin = executable_path(herdr_binary())
	session.herdr_wrapper_dir = M.lifecycle_wrapper_dir()
	session.herdr_agent_name = agent_name or M.agent_name(session.id, session.backend)
	session.herdr_route_path = M.route_path(session.herdr_agent_name)
	session.herdr_workspace_id = vim.env.HERDR_WORKSPACE_ID
	session.herdr_tab_id = vim.env.HERDR_TAB_ID
	session.herdr_host_pane_id = vim.env.HERDR_PANE_ID
	-- New panes need the route before the agent starts. Existing panes keep
	-- their current owner until the new terminal attachment is ready.
	if not agent_name then
		return M.write_route(session)
	end
	local lines, err = route_lines(session)
	session.pending_route = lines ~= nil
	return lines ~= nil, err
end

---Reports which Neovim pane owns a backing Agent agent.
---This metadata is advisory, so reporting failures never interrupt startup.
function M.report_host(session)
	if not session or not session.herdr_pane_id or not session.herdr_host_pane_id then
		return
	end
	run({
		"pane",
		"report-metadata",
		session.herdr_pane_id,
		"--source",
		"nvim:opencode-host",
		"--token",
		"nvim_host_pane=" .. session.herdr_host_pane_id,
	})
end

function M.pane_split_args(session)
	local current_path = vim.env.PATH or ""
	local wrapper_dir = session.herdr_wrapper_dir or M.lifecycle_wrapper_dir()
	local wrapped_path = wrapper_dir .. (current_path ~= "" and (":" .. current_path) or "")
	local args = {
		"pane",
		"split",
		session.herdr_host_pane_id,
		"--direction",
		"right",
		"--ratio",
		"0.4",
		"--cwd",
		session.cwd,
		"--env",
		"OPENCODE_NVIM_STATE_FILE=" .. session.herdr_route_path,
		"--env",
		"OPENCODE_CONFIG_CONTENT=" .. (session.tandem_env.OPENCODE_CONFIG_CONTENT or ""),
		"--env",
		"TANDEM_ROOT=" .. (session.tandem_env.TANDEM_ROOT or session.cwd),
		"--env",
		"TANDEM_REAL_BIN=" .. (session.tandem_env.TANDEM_BIN or "tandem"),
		"--env",
		"TANDEM_BIN=" .. wrapper_dir .. "/agent-tandem",
		"--env",
		"OPENCODE_THREAD_ID=",
		"--env",
		"OPENCODE_REAL_BIN=" .. session.opencode_real_bin,
		"--env",
		"OPENCODE_HERDR_BIN=" .. session.herdr_real_bin,
		"--env",
		"PATH=" .. wrapped_path,
		"--focus",
	}
	if session.tandem_env.XDG_STATE_HOME then
		vim.list_extend(args, { "--env", "XDG_STATE_HOME=" .. session.tandem_env.XDG_STATE_HOME })
	end
	if session.backend == "pi" then
		vim.list_extend(args, { "--env", "PI_REAL_BIN=" .. session.pi_real_bin })
	end
	return args
end

function M.parse_pane_split(output)
	local ok, response = pcall(vim.json.decode, output or "")
	if not ok or type(response) ~= "table" or type(response.result) ~= "table" then
		return nil, "invalid Herdr pane response"
	end
	local pane = response.result.pane or response.result.root_pane
	if type(pane) ~= "table" or not pane.pane_id then
		return nil, "Herdr pane response did not include a pane id"
	end
	return pane.pane_id
end

local function shell_is_ready(output)
	local ok, response = pcall(vim.json.decode, output or "")
	local result = ok and type(response) == "table" and response.result or nil
	local info = type(result) == "table" and result.process_info or nil
	if type(info) ~= "table" or type(info.shell_pid) ~= "number" then
		return false
	end
	if info.foreground_process_group_id == info.shell_pid then
		return true
	end
	for _, process in ipairs(info.foreground_processes or {}) do
		if process.pid == info.shell_pid then
			return true
		end
	end
	return false
end

local function wait_for_shell(pane_id, opts, attempt)
	attempt = attempt or 1
	local function retry(result, message)
		if attempt >= SHELL_READY_ATTEMPTS then
			if opts.on_error then
				opts.on_error(result, message or "timed out waiting for the Agent pane shell")
			end
			return
		end
		vim.defer_fn(function()
			wait_for_shell(pane_id, opts, attempt + 1)
		end, SHELL_READY_DELAY_MS)
	end
	run({ "pane", "process-info", "--pane", pane_id }, {
		on_error = retry,
		on_success = function(result)
			if shell_is_ready(result.stdout) then
				opts.on_success(result)
				return
			end
			retry(result)
		end,
	})
end

function M.agent_start_args(session)
	local args = {
		"agent",
		"start",
		session.herdr_agent_name,
		"--kind",
		session.backend or "opencode",
		"--pane",
		session.herdr_pane_id,
		"--timeout",
		"60000",
		"--",
	}
	local command = require("agents.backend").interactive_args(session)
	for index = 2, #command do
		table.insert(args, command[index])
	end
	assert(session.tandem_env, "Tandem launch settings are required")
	return args
end

local function start_agent_when_available(session, opts, attempt)
	attempt = attempt or 1
	wait_for_shell(session.herdr_pane_id, {
		on_error = opts.on_error,
		on_success = function()
			run(M.agent_start_args(session), {
				on_success = opts.on_success,
				on_error = function(result, message)
					local pane_busy = tostring(message or ""):find("agent_pane_busy", 1, true) ~= nil
					if not pane_busy or attempt >= SHELL_READY_ATTEMPTS then
						if opts.on_error then
							opts.on_error(result, message)
						end
						return
					end
					vim.defer_fn(function()
						start_agent_when_available(session, opts, attempt + 1)
					end, SHELL_READY_DELAY_MS)
				end,
			})
		end,
	})
end

function M.create_backing_agent(session, opts)
	opts = opts or {}
	if not session.tandem_env then
		local config, err, root = tandem.config(session.cwd, false)
		local env
		if config then
			env, err =
				require("agents.backend").environment(config, { root = root, backend = session.backend or "opencode" })
		end
		if not env then
			if opts.on_error then
				opts.on_error({ code = 1, stderr = err, stdout = "" }, err)
			end
			return
		end
		session.tandem_env = env
	end
	run(M.pane_split_args(session), {
		on_error = opts.on_error,
		on_success = function(result)
			local pane_id, err = M.parse_pane_split(result.stdout)
			if not pane_id then
				if opts.on_error then
					opts.on_error(result, err)
				end
				return
			end
			session.herdr_pane_id = pane_id
			M.report_host(session)
			start_agent_when_available(session, {
				on_error = function(start_result, message)
					M.restore_host_view(session, function()
						M.close_pane(session)
						if opts.on_error then
							opts.on_error(start_result, message)
						end
					end)
				end,
				on_success = function(start_result)
					if session.herdr_route_path and not M.write_launch_metadata(session) then
						util.notify("Could not record Tandem launch configuration", vim.log.levels.WARN)
					end
					M.restore_host_view(session, function()
						if opts.on_success then
							opts.on_success(start_result)
						end
					end)
				end,
			})
		end,
	})
end

function M.restore_host_view(session, callback)
	local function zoom_host()
		run({ "pane", "zoom", session.herdr_host_pane_id, "--on" }, {
			on_error = function()
				if callback then
					callback()
				end
			end,
			on_success = function()
				if callback then
					callback()
				end
			end,
		})
	end
	run({ "pane", "focus", "--pane", session.herdr_pane_id, "--direction", "left" }, {
		on_error = zoom_host,
		on_success = zoom_host,
	})
end

function M.attach(session, on_exit)
	local job_id
	local ok = pcall(vim.api.nvim_buf_call, session.bufnr, function()
		job_id = vim.fn.jobstart({ herdr_binary(), "agent", "attach", session.herdr_agent_name }, {
			term = true,
			on_exit = function(exited_job_id, code)
				if on_exit then
					on_exit(exited_job_id, code)
				end
			end,
		})
	end)
	if not ok or not job_id or job_id <= 0 then
		return nil
	end
	return job_id
end

-- jobstart only confirms that the CLI launched. A rejected attachment can
-- print an error and exit before the terminal is ready for the first paste.
function M.confirm_attachment(session)
	if not session.job_id or vim.fn.jobwait({ session.job_id }, 0)[1] ~= -1 then
		return false
	end
	local routed, err = M.write_route(session)
	if not routed then
		vim.fn.jobstop(session.job_id)
		util.notify(err or "Failed to update Agent Herdr routing state", vim.log.levels.ERROR)
		return false
	end
	session.pending_route = nil
	M.report_host(session)
	return true
end

function M.agent_exists(agent_name, callback)
	run({ "agent", "get", agent_name }, {
		on_success = function(result)
			callback(true, result)
		end,
		on_error = function(result)
			callback(false, result)
		end,
	})
end

function M.close_pane(session, opts)
	opts = opts or {}
	if not session or not session.herdr_pane_id then
		if opts.on_success then
			opts.on_success({ code = 0, stdout = "", stderr = "" })
		end
		return
	end
	run({ "pane", "close", session.herdr_pane_id }, opts)
end

function M.rename_tab(session, title)
	if not session or not session.herdr_tab_id or not title or title == "" then
		return
	end
	run({ "tab", "rename", session.herdr_tab_id, title })
end

function M.filter_agents(agents, represented, opts)
	local matches = {}
	represented = represented or {}
	opts = opts or {}
	for _, agent in ipairs(agents or {}) do
		local name = agent.name
		if
			type(name) == "string"
			and (name:sub(1, #AGENT_PREFIX) == AGENT_PREFIX or name:sub(1, 11) == "nvim-pi-td-")
			and (agent.agent == "opencode" or agent.agent == "pi")
			and (not opts.backend or agent.agent == opts.backend)
			and not represented[name]
			and (not opts.tab_id or agent.tab_id == opts.tab_id)
			and vim.fn.filereadable(M.route_path(name)) == 1
		then
			table.insert(matches, agent)
		end
	end
	table.sort(matches, function(left, right)
		return (left.name or "") < (right.name or "")
	end)
	return matches
end

function M.list_agents(opts)
	opts = opts or {}
	run({ "agent", "list" }, {
		on_error = opts.on_error,
		on_success = function(result)
			local ok, response = pcall(vim.json.decode, result.stdout or "", { luanil = { object = true } })
			local agents = ok and response and response.result and response.result.agents or nil
			if type(agents) ~= "table" then
				if opts.on_error then
					opts.on_error(result, "invalid Herdr agent list response")
				end
				return
			end
			if opts.on_success then
				opts.on_success(agents)
			end
		end,
	})
end

return M
