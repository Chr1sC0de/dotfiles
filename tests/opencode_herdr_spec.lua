vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/config/nvim")
vim.opt.runtimepath:append(".")
package.path = table.concat({
	vim.fn.getcwd() .. "/config/nvim/lua/?.lua",
	vim.fn.getcwd() .. "/config/nvim/lua/?/init.lua",
	package.path,
}, ";")

dofile("tests/support/tandem.lua")
local herdr = require("agents.herdr")

local function assert_equal(actual, expected, label)
	if not vim.deep_equal(actual, expected) then
		error(string.format("%s: expected %s, got %s", label, vim.inspect(expected), vim.inspect(actual)))
	end
end

local function assert_contains(values, expected, label)
	for _, value in ipairs(values) do
		if value == expected then
			return
		end
	end
	error(string.format("%s: expected %q in %s", label, expected, vim.inspect(values)))
end

local tests = {}

tests["agent names are valid and bounded"] = function()
	local name = herdr.agent_name(123456789)
	assert_equal(name:match("^[a-z][a-z0-9_-]*$") ~= nil, true, "agent name syntax")
	assert_equal(#name <= 32, true, "agent name length")
end

tests["chat creates an unfocused workspace tab"] = function()
	local args = herdr.tab_create_args({
		tandem_env = { OPENCODE_CONFIG_CONTENT = "{}" },
		opencode_real_bin = "/usr/local/bin/opencode",
		cwd = "/tmp/project with spaces",
		herdr_workspace_id = "w7",
		herdr_host_pane_id = "w7:p1",
		herdr_real_bin = "/usr/local/bin/herdr",
		herdr_route_path = "/tmp/opencode.route",
		herdr_wrapper_dir = "/tmp/opencode-wrapper",
	})
	assert_equal(args[1], "tab", "command group")
	assert_equal(args[2], "create", "command")
	assert_contains(args, "w7", "workspace")
	assert_contains(args, "/tmp/project with spaces", "cwd")
	assert_contains(args, "OPENCODE_NVIM_STATE_FILE=/tmp/opencode.route", "route env")
	assert_contains(args, "OPENCODE_THREAD_ID=", "thread reset")
	assert_contains(args, "--no-focus", "startup visibility")
end

tests["managed attachments move the hook and Tandem together, not on a failed start"] = function()
	local tandem = require("agents.tandem")
	local status, jobstart, jobwait = tandem.status, vim.fn.jobstart, vim.fn.jobwait
	local root = vim.fn.getcwd()
	local editor = { root = root, editor = "first", connected = true }
	tandem.status = function()
		return editor
	end
	local function session(id, backend)
		return {
			id = id,
			bufnr = vim.api.nvim_get_current_buf(),
			cwd = root,
			backend = backend,
			tandem_root = root,
			hook_server = "server-" .. id,
			hook_token = "token-" .. id,
		}
	end
	for _, backend in ipairs({ "opencode", "pi" }) do
		editor.editor = "first"
		local original = session(1, backend)
		original.tandem_env = { TANDEM_BIN = "/path with spaces/tandem", TANDEM_ROOT = root }
		assert(herdr.prepare(original))
		original.herdr_workspace_id = "w1"
		original.herdr_host_pane_id = "w1:p1"
		local args = herdr.tab_create_args(original)
		assert_contains(args, "TANDEM_BIN=" .. original.herdr_wrapper_dir .. "/agent-tandem", "route wrapper")
		assert_contains(args, "TANDEM_REAL_BIN=/path with spaces/tandem", "real CLI")
		local path = original.herdr_route_path
		local before = { "server-1", "1", "token-1", "first", root }
		assert_equal(vim.fn.readfile(path), before, "initial route")

		local next_session = session(2, backend)
		editor.editor = "second"
		editor.root = "/other"
		assert(not herdr.prepare(next_session, original.herdr_agent_name))
		editor.root, editor.connected = root, false
		assert(not herdr.prepare(next_session, original.herdr_agent_name))
		editor.connected = true
		assert(herdr.prepare(next_session, original.herdr_agent_name))
		vim.fn.jobstart = function()
			return -1
		end
		assert(not herdr.attach(next_session))
		assert_equal(vim.fn.readfile(path), before, "failed attach leaves route intact")
		vim.fn.jobstart = function()
			return 99
		end
		next_session.job_id = assert(herdr.attach(next_session))
		assert_equal(vim.fn.readfile(path), before, "jobstart does not transfer ownership")
		vim.fn.jobwait = function()
			return { 23 }
		end
		assert(not herdr.confirm_attachment(next_session))
		assert_equal(vim.fn.readfile(path), before, "rejected attachment leaves route intact")
		vim.fn.jobwait = function()
			return { -1 }
		end
		assert(herdr.confirm_attachment(next_session))
		assert_equal(vim.fn.readfile(path), { "server-2", "2", "token-2", "second", root }, "new route")
		editor.editor = "third"
		assert(herdr.write_route(next_session))
		assert_equal(vim.fn.readfile(path)[4], "third", "manual resync")
		herdr.remove_route(next_session)
	end
	tandem.status, vim.fn.jobstart, vim.fn.jobwait = status, jobstart, jobwait
end

tests["tab create response yields the backing pane"] = function()
	local pane_id = herdr.parse_tab_create(
		vim.json.encode({ result = { tab = { tab_id = "w7:t3" }, root_pane = { pane_id = "w7:p9" } } })
	)
	assert_equal(pane_id, "w7:p9", "pane id")
	local missing, err = herdr.parse_tab_create("{}")
	assert_equal(missing, nil, "invalid response")
	assert_equal(type(err), "string", "invalid response message")
end

tests["chat launch leaves host focus and layout alone"] = function()
	local calls = {}
	herdr._test.run = function(args, opts)
		table.insert(calls, args)
		local command = args[1] .. " " .. args[2]
		if command == "tab create" then
			opts.on_success({
				code = 0,
				stderr = "",
				stdout = vim.json.encode({
					result = { tab = { tab_id = "w7:t3" }, root_pane = { pane_id = "w7:p9" } },
				}),
			})
		elseif command == "pane process-info" then
			opts.on_success({
				code = 0,
				stderr = "",
				stdout = vim.json.encode({
					result = { process_info = { shell_pid = 17, foreground_process_group_id = 17 } },
				}),
			})
		else
			if opts.on_success then
				opts.on_success({ code = 0, stderr = "", stdout = "" })
			end
		end
	end
	local ready = false
	local session = {
		tandem_env = { OPENCODE_CONFIG_CONTENT = "{}" },
		opencode_real_bin = "/usr/bin/opencode",
		cwd = "/tmp/project",
		herdr_agent_name = "nvim-opencode-td-123-1",
		herdr_workspace_id = "w7",
		herdr_host_pane_id = "w7:p1",
		herdr_real_bin = "/usr/bin/herdr",
		herdr_route_path = "/tmp/route",
		herdr_wrapper_dir = "/tmp/wrapper",
	}
	herdr.create_backing_agent(session, {
		on_success = function()
			ready = true
		end,
	})
	herdr._test.run = nil

	assert_equal(session.herdr_pane_id, "w7:p9", "created pane")
	assert_equal(session.herdr_tab_id, "w7:t3", "backing tab")
	assert_equal(calls[2], {
		"pane",
		"report-metadata",
		"w7:p9",
		"--source",
		"nvim:opencode-host",
		"--token",
		"nvim_host_pane=w7:p1",
	}, "report Neovim host")
	assert_equal(calls[3], { "pane", "process-info", "--pane", "w7:p9" }, "wait for shell")
	assert_equal(calls[4][1], "agent", "agent fourth")
	assert_contains(calls[4], "--standalone", "private backend through Herdr")
	assert_contains(calls[1], "OPENCODE_CONFIG_CONTENT={}", "launch configuration forwarded")
	assert_equal(#calls, 4, "no focus or zoom commands")
	assert_equal(ready, true, "ready callback")
end

tests["host metadata reporting is best effort"] = function()
	local calls = {}
	herdr._test.run = function(args, opts)
		table.insert(calls, vim.deepcopy(args))
		if opts.on_error then
			opts.on_error({ code = 1, stderr = "unavailable", stdout = "" }, "unavailable")
		end
	end
	herdr.report_host({ herdr_pane_id = "w7:p9", herdr_host_pane_id = "w7:p1" })
	herdr._test.run = nil

	assert_equal(calls[1], {
		"pane",
		"report-metadata",
		"w7:p9",
		"--source",
		"nvim:opencode-host",
		"--token",
		"nvim_host_pane=w7:p1",
	}, "metadata command")
end

tests["chat launch retries while Herdr still considers the new pane busy"] = function()
	local agent_attempts = 0
	local ready = false
	local failed = false
	herdr._test.run = function(args, opts)
		local command = args[1] .. " " .. args[2]
		if command == "tab create" then
			opts.on_success({
				code = 0,
				stderr = "",
				stdout = vim.json.encode({
					result = { tab = { tab_id = "w7:t3" }, root_pane = { pane_id = "w7:p10" } },
				}),
			})
		elseif command == "pane process-info" then
			opts.on_success({
				code = 0,
				stderr = "",
				stdout = vim.json.encode({
					result = { process_info = { shell_pid = 17, foreground_process_group_id = 17 } },
				}),
			})
		elseif command == "agent start" then
			agent_attempts = agent_attempts + 1
			if agent_attempts == 1 then
				opts.on_error({ code = 1, stderr = "", stdout = "" }, '{"error":{"code":"agent_pane_busy"}}')
			else
				opts.on_success({ code = 0, stderr = "", stdout = "" })
			end
		else
			if opts.on_success then
				opts.on_success({ code = 0, stderr = "", stdout = "" })
			end
		end
	end
	local old_defer_fn = vim.defer_fn
	vim.defer_fn = function(callback)
		callback()
	end
	herdr.create_backing_agent({
		tandem_env = { OPENCODE_CONFIG_CONTENT = "{}" },
		opencode_real_bin = "/usr/bin/opencode",
		cwd = "/tmp/project",
		herdr_agent_name = "nvim-opencode-td-123-busy",
		herdr_workspace_id = "w7",
		herdr_host_pane_id = "w7:p1",
		herdr_real_bin = "/usr/bin/herdr",
		herdr_route_path = "/tmp/route-busy",
		herdr_wrapper_dir = "/tmp/wrapper",
	}, {
		on_error = function()
			failed = true
		end,
		on_success = function()
			ready = true
		end,
	})
	vim.defer_fn = old_defer_fn
	herdr._test.run = nil

	assert_equal(agent_attempts, 2, "agent start attempts")
	assert_equal(ready, true, "ready callback")
	assert_equal(failed, false, "failure callback")
end

tests["agent start targets the backing pane"] = function()
	local args = herdr.agent_start_args({
		tandem_env = { OPENCODE_CONFIG_CONTENT = "{}" },
		cwd = "/tmp/project",
		herdr_agent_name = "nvim-opencode-td-123-2",
		herdr_pane_id = "w7:p9",
	})
	assert_equal(args, {
		"agent",
		"start",
		"nvim-opencode-td-123-2",
		"--kind",
		"opencode",
		"--pane",
		"w7:p9",
		"--timeout",
		"60000",
		"--",
		"--standalone",
		"/tmp/project",
	}, "agent start args")
end

tests["reattach candidates require Neovim route state"] = function()
	local route_path = vim.fn.tempname()
	vim.fn.writefile({ "server", "1", "token" }, route_path)
	local original_route_path = herdr.route_path
	herdr.route_path = function(name)
		return name == "nvim-opencode-td-123-2" and route_path or route_path .. ".missing"
	end
	local candidates = herdr.filter_agents({
		{ name = "nvim-opencode-td-123-2", agent = "opencode", workspace_id = "w7", pane_id = "w7:p9" },
		{ name = "reviewer", agent = "opencode", workspace_id = "w7", pane_id = "w7:p2" },
	}, {})
	herdr.route_path = original_route_path
	vim.fn.delete(route_path)
	assert_equal(#candidates, 1, "candidate count")
	assert_equal(candidates[1].name, "nvim-opencode-td-123-2", "candidate name")
end

tests["reattach candidates can be limited to the current Herdr tab"] = function()
	local route_path = vim.fn.tempname()
	vim.fn.writefile({ "server", "1", "token" }, route_path)
	local original_route_path = herdr.route_path
	herdr.route_path = function()
		return route_path
	end
	local candidates = herdr.filter_agents({
		{ name = "nvim-opencode-td-123-2", agent = "opencode", tab_id = "w7:t1" },
		{ name = "nvim-opencode-td-123-3", agent = "opencode", tab_id = "w7:t2" },
	}, {}, { tab_id = "w7:t1" })
	herdr.route_path = original_route_path
	vim.fn.delete(route_path)

	assert_equal(#candidates, 1, "candidate count")
	assert_equal(candidates[1].name, "nvim-opencode-td-123-2", "same-tab candidate")
end

tests["legacy native-write agents are not silently reattached"] = function()
	local route_path = vim.fn.tempname()
	vim.fn.writefile({ "server", "1", "token" }, route_path)
	local original_route_path = herdr.route_path
	herdr.route_path = function()
		return route_path
	end
	local candidates = herdr.filter_agents({
		{ name = "nvim-opencode-123-legacy", agent = "opencode" },
		{ name = "nvim-opencode-td-123-new", agent = "opencode" },
	}, {})
	herdr.route_path = original_route_path
	vim.fn.delete(route_path)
	assert_equal(#candidates, 1, "only managed launches can reattach")
	assert_equal(candidates[1].name, "nvim-opencode-td-123-new", "managed candidate")
end

for name, test in pairs(tests) do
	local ok, err = xpcall(test, debug.traceback)
	if not ok then
		error(name .. "\n" .. err)
	end
end

print("opencode_herdr_spec.lua: ok")
