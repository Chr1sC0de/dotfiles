vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/config/nvim")
vim.opt.runtimepath:append(".")
package.path = table.concat({
	vim.fn.getcwd() .. "/config/nvim/lua/?.lua",
	vim.fn.getcwd() .. "/config/nvim/lua/?/init.lua",
	package.path,
}, ";")

vim.g.opencode_chat_test = true

local chat = require("agents.chat")
local herdr = require("agents.herdr")
local state = require("agents.state")
require("agents.selection").get = function()
	return "opencode"
end

vim.notify = function() end

local function assert_equal(actual, expected, label)
	if not vim.deep_equal(actual, expected) then
		error(string.format("%s: expected %s, got %s", label, vim.inspect(expected), vim.inspect(actual)))
	end
end

local function reset_state()
	state.opencode_active_buf = nil
	state.opencode_buf = nil
	state.opencode_deleted_jobs = {}
	state.opencode_job_id = nil
	state.opencode_session_order = {}
	state.opencode_sessions = {}
	state.next_opencode_session_id = 1
end

local function make_session(job_id)
	reset_state()
	local bufnr = vim.api.nvim_create_buf(false, true)
	local session = {
		id = 1,
		bufnr = bufnr,
		cwd = vim.fn.getcwd(),
		started_at = os.time(),
		job_id = job_id,
		exited = false,
		launch_mode = "herdr",
		launch_status = "attached",
		herdr_agent_name = "nvim-opencode-test-1",
		herdr_pane_id = "w1:p2",
		herdr_route_path = "/tmp/opencode-test.route",
		herdr_tab_id = "w1:t2",
		task_status = "IDLE",
	}

	vim.b[bufnr].opencode_chat = true
	vim.b[bufnr].opencode_session_id = session.id
	vim.b[bufnr].opencode_job_id = job_id
	state.opencode_sessions[bufnr] = session
	state.opencode_session_order = { bufnr }
	state.opencode_active_buf = bufnr
	state.opencode_buf = bufnr
	state.opencode_job_id = job_id
	return session
end

local tests = {}

tests["chat buffers show persistent virtual keybinding help"] = function()
	local bufnr = vim.api.nvim_create_buf(false, true)
	local session = {
		id = 9,
		bufnr = bufnr,
		cwd = vim.fn.getcwd(),
		started_at = os.time(),
		launch_mode = "direct",
		launch_status = "starting",
		task_status = "IDLE",
	}
	chat._test.initialize_chat_buffer(session)
	local marks = vim.api.nvim_buf_get_extmarks(bufnr, chat._test.chat_help_namespace, 0, -1, { details = true })
	assert_equal(#marks, 1, "help extmark")
	local text = marks[1][4].virt_lines[1][1][1]
	assert_equal(text:find("<leader>aa toggle", 1, true) ~= nil, true, "toggle help")
	assert_equal(text:find("<leader>an new", 1, true) ~= nil, true, "new chat help")
	vim.api.nvim_buf_delete(bufnr, { force = true })
	state.opencode_sessions[bufnr] = nil
end

tests["attachment loss preserves a live Herdr agent"] = function()
	local session = make_session(41)
	local close_calls = 0
	local original_agent_exists = herdr.agent_exists
	local original_close_pane = herdr.close_pane
	herdr.agent_exists = function(_, callback)
		callback(true, {})
	end
	herdr.close_pane = function()
		close_calls = close_calls + 1
	end

	chat._test.handle_herdr_attachment_exit(session, 41, 0)
	assert_equal(
		vim.wait(1000, function()
			return session.launch_status == "detached"
		end),
		true,
		"detach callback"
	)
	assert_equal(state.opencode_sessions[session.bufnr], session, "session retained")
	assert_equal(vim.api.nvim_buf_is_valid(session.bufnr), true, "buffer retained")
	assert_equal(state.opencode_active_buf, nil, "active target cleared")
	assert_equal(close_calls, 0, "pane not closed")

	herdr.agent_exists = original_agent_exists
	herdr.close_pane = original_close_pane
	vim.api.nvim_buf_delete(session.bufnr, { force = true })
end

tests["agent exit closes the owned pane and deletes the buffer"] = function()
	local session = make_session(42)
	local bufnr = session.bufnr
	local replacement_bufnr = vim.api.nvim_create_buf(false, true)
	local replacement = {
		id = 2,
		bufnr = replacement_bufnr,
		cwd = vim.fn.getcwd(),
		started_at = os.time(),
		exited = false,
		launch_mode = "herdr",
		launch_status = "starting",
		task_status = "IDLE",
	}
	vim.b[replacement_bufnr].opencode_chat = true
	vim.b[replacement_bufnr].opencode_session_id = replacement.id
	state.opencode_sessions[replacement_bufnr] = replacement
	state.opencode_session_order = { bufnr, replacement_bufnr }
	local close_calls = 0
	local route_removals = 0
	local original_agent_exists = herdr.agent_exists
	local original_close_pane = herdr.close_pane
	local original_remove_route = herdr.remove_route
	herdr.agent_exists = function(_, callback)
		callback(false, {})
	end
	herdr.close_pane = function(target)
		assert_equal(target.herdr_pane_id, "w1:p2", "closed pane")
		close_calls = close_calls + 1
	end
	herdr.remove_route = function(target)
		assert_equal(target.herdr_route_path, "/tmp/opencode-test.route", "removed route")
		route_removals = route_removals + 1
	end

	chat._test.handle_herdr_attachment_exit(session, 42, 23)
	assert_equal(
		vim.wait(1000, function()
			return state.opencode_sessions[bufnr] == nil
		end),
		true,
		"exit callback"
	)
	assert_equal(vim.api.nvim_buf_is_valid(bufnr), false, "buffer deleted")
	assert_equal(state.opencode_active_buf, replacement_bufnr, "replacement activated")
	assert_equal(close_calls, 1, "fallback pane close")
	assert_equal(route_removals, 1, "route cleanup")

	herdr.agent_exists = original_agent_exists
	herdr.close_pane = original_close_pane
	herdr.remove_route = original_remove_route
	vim.api.nvim_buf_delete(replacement_bufnr, { force = true })
end

tests["explicit deletion suppresses attachment-exit cleanup"] = function()
	local session = make_session(43)
	local agent_checks = 0
	local original_agent_exists = herdr.agent_exists
	herdr.agent_exists = function()
		agent_checks = agent_checks + 1
	end
	state.opencode_deleted_jobs[43] = true

	chat._test.handle_herdr_attachment_exit(session, 43, 0)
	assert_equal(state.opencode_deleted_jobs[43], nil, "deletion marker consumed")
	assert_equal(state.opencode_sessions[session.bufnr], session, "session left to delete callback")
	assert_equal(agent_checks, 0, "agent lookup suppressed")

	herdr.agent_exists = original_agent_exists
	vim.api.nvim_buf_delete(session.bufnr, { force = true })
end

tests["queued paste does not start its readiness fallback before attachment"] = function()
	local session = make_session(nil)
	session.launch_status = "starting"
	session.paste_ready = false

	assert_equal(chat.paste("queued while Herdr starts"), true, "paste accepted")
	assert_equal(session.pending_pastes, { "queued while Herdr starts" }, "paste queued")
	assert_equal(session.pending_paste_timer, nil, "fallback waits for terminal attachment")

	vim.api.nvim_buf_delete(session.bufnr, { force = true })
end

tests["concurrent sends share workspace discovery and reattach once"] = function()
	reset_state()
	local bufnr = vim.api.nvim_create_buf(false, true)
	local attached_session = {
		bufnr = bufnr,
		exited = false,
		job_id = nil,
		launch_mode = "herdr",
		launch_status = "starting",
		paste_ready = false,
	}
	local list_calls = 0
	local list_opts
	local attached_agent
	local original_available = herdr.available
	local original_filter_agents = herdr.filter_agents
	local original_list_agents = herdr.list_agents
	herdr.available = function()
		return true
	end
	herdr.list_agents = function(opts)
		list_calls = list_calls + 1
		list_opts = opts
	end
	herdr.filter_agents = function(agents, _, opts)
		if opts then
			assert_equal(type(opts.scope), "function", "workspace filter")
		end
		return agents
	end
	chat._test.attach_existing_agent = function(agent)
		attached_agent = agent
		return attached_session
	end

	assert_equal(chat.paste("first"), true, "first paste accepted")
	assert_equal(chat.paste("second"), true, "second paste accepted")
	assert_equal(list_calls, 1, "one discovery")
	list_opts.on_success({ { name = "nvim-opencode-test", agent = "opencode", tab_id = vim.env.HERDR_TAB_ID } })
	assert_equal(attached_agent.name, "nvim-opencode-test", "unique candidate attached")
	assert_equal(attached_session.pending_pastes, { "first", "second" }, "ordered queued pastes")

	chat._test.attach_existing_agent = nil
	herdr.available = original_available
	herdr.filter_agents = original_filter_agents
	herdr.list_agents = original_list_agents
	vim.api.nvim_buf_delete(bufnr, { force = true })
end

tests["multiple workspace sessions use the picker choice"] = function()
	reset_state()
	local bufnr = vim.api.nvim_create_buf(false, true)
	local attached_session = {
		bufnr = bufnr,
		exited = false,
		job_id = nil,
		launch_mode = "herdr",
		launch_status = "starting",
		paste_ready = false,
	}
	local chosen_agent
	local original_available = herdr.available
	local original_filter_agents = herdr.filter_agents
	local original_list_agents = herdr.list_agents
	local original_select = vim.ui.select
	herdr.available = function()
		return true
	end
	herdr.list_agents = function(opts)
		opts.on_success({ { name = "first" }, { name = "second" } })
	end
	herdr.filter_agents = function(agents)
		return agents
	end
	vim.ui.select = function(items, _, callback)
		assert_equal(#items, 2, "picker candidates")
		callback(items[2])
	end
	chat._test.attach_existing_agent = function(agent)
		chosen_agent = agent
		return attached_session
	end

	assert_equal(chat.paste("picked"), true, "paste accepted")
	assert_equal(chosen_agent.name, "second", "picker choice attached")
	assert_equal(attached_session.pending_pastes, { "picked" }, "paste queued for choice")

	chat._test.attach_existing_agent = nil
	herdr.available = original_available
	herdr.filter_agents = original_filter_agents
	herdr.list_agents = original_list_agents
	vim.ui.select = original_select
	vim.api.nvim_buf_delete(bufnr, { force = true })
end

tests["toggle reattaches and focuses a unique workspace session"] = function()
	reset_state()
	local source_bufnr = vim.api.nvim_create_buf(false, true)
	local target_bufnr = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_set_current_buf(source_bufnr)
	local attached_session = {
		bufnr = target_bufnr,
		exited = false,
		job_id = nil,
		launch_mode = "herdr",
		launch_status = "starting",
		paste_ready = false,
	}
	local focused_bufnr
	local original_available = herdr.available
	local original_filter_agents = herdr.filter_agents
	local original_list_agents = herdr.list_agents
	local original_focus = chat.focus
	herdr.available = function()
		return true
	end
	herdr.list_agents = function(opts)
		opts.on_success({ { name = "workspace" } })
	end
	herdr.filter_agents = function(agents)
		return agents
	end
	chat._test.attach_existing_agent = function()
		return attached_session
	end
	chat.focus = function(bufnr)
		focused_bufnr = bufnr
		return true
	end

	chat.toggle()
	assert_equal(focused_bufnr, target_bufnr, "reattached buffer focused")

	chat._test.attach_existing_agent = nil
	chat.focus = original_focus
	herdr.available = original_available
	herdr.filter_agents = original_filter_agents
	herdr.list_agents = original_list_agents
	vim.api.nvim_buf_delete(source_bufnr, { force = true })
	vim.api.nvim_buf_delete(target_bufnr, { force = true })
end

for name, test in pairs(tests) do
	local ok, err = xpcall(test, debug.traceback)
	if not ok then
		error(name .. "\n" .. err)
	end
end

print("opencode_chat_herdr_lifecycle_spec.lua: ok")
