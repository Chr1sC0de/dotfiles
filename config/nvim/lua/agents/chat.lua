local constants = require("agents.constants")
local herdr = require("agents.herdr")
local state = require("agents.state")
local util = require("agents.util")
local tandem = require("agents.tandem")
local backend = require("agents.backend")
local attachment = require("agents.attachment")
local agents = require("agents.selection")

--- Utility functions for launching and interacting with Agent terminal chat buffers.
local M = {}
local CHAT_HELP_NAMESPACE = vim.api.nvim_create_namespace("opencode-chat-help")
local CHAT_HELP =
	" Agent: <leader>aa toggle · <leader>an new · <leader>ab sessions · <leader>aA attach · <C-\\><C-n> normal mode "
local recent_scrollback
local stop_task_timer
local stop_pending_paste_timer
local stop_paste_ready_timer
local mark_paste_ready
local handle_herdr_attachment_exit
local resolutions = {}
-- Retain exact-session ownership across terminal detach (the agent keeps running).
state.native_session_owners = state.native_session_owners or {}
local function native_key(opts)
	local cwd = opts.cwd or vim.fn.getcwd()
	cwd = vim.uv.fs_realpath(cwd) or vim.fs.normalize(cwd)
	return table.concat({ opts.backend or "opencode", cwd, opts.native_session_id or "" }, "\n")
end
local function resolution_for_target()
	local project, id = agents.project(), agents.get()
	local key = project .. "\n" .. id
	resolutions[key] = resolutions[key]
		or {
			project = project,
			backend = id,
			cwd = vim.fn.getcwd(),
			focus = false,
			in_flight = false,
			pastes = {},
		}
	return resolutions[key]
end

local function selected_target(session)
	return (session.backend or "opencode") == agents.get()
		and (not session.project or session.project == agents.project())
end

local ASKING_PATTERNS = {
	"which option",
	"which one",
	"which should",
	"do you want",
	"what should",
	"please confirm",
	"can you confirm",
	"choose",
	"reply with",
	"need you to",
	"before i can",
	"before proceeding",
	"how would you like",
}

local OPTIONAL_PATTERNS = {
	"if you want",
	"i can also",
	"let me know if",
	"would you like me to also",
}

local function ensure_session_state()
	state.opencode_deleted_jobs = state.opencode_deleted_jobs or {}
	state.opencode_hook_token = state.opencode_hook_token
		or vim.fn.sha256(tostring((vim.uv or vim.loop).hrtime()) .. ":" .. vim.fn.tempname())
	state.opencode_sessions = state.opencode_sessions or {}
	state.opencode_session_order = state.opencode_session_order or {}
	state.next_opencode_session_id = state.next_opencode_session_id or 1
end

local TASK_ACTIVE = {
	RUN = true,
	WAIT = true,
}

local TASK_TERMINAL = {
	DONE = true,
	ERR = true,
}

local PENDING_PASTE_FALLBACK_MS = 2000
local PASTE_READY_DEFER_MS = 500

local function hook_socket_path()
	local run_dir = vim.fn.stdpath("run")
	if run_dir == "" then
		run_dir = vim.fn.stdpath("cache")
	end

	return util.join_path(run_dir, "opencode-chat-hooks." .. vim.fn.getpid() .. ".sock")
end

local function server_is_listening(path)
	if not path or path == "" then
		return false
	end

	for _, server in ipairs(vim.fn.serverlist()) do
		if server == path then
			return true
		end
	end

	return false
end

local function ensure_hook_server(path)
	ensure_session_state()
	path = path or state.opencode_hook_server
	if path and server_is_listening(path) then
		state.opencode_hook_server = path
		return path
	end

	path = path or hook_socket_path()
	local ok, server = pcall(vim.fn.serverstart, path)
	if not ok or not server or server == "" then
		return nil
	end

	state.opencode_hook_server = server
	return server
end

local function session_hook_env(session)
	local server = ensure_hook_server(session.hook_server)
	if not server then
		return nil
	end

	session.hook_server = server
	session.hook_token = state.opencode_hook_token
	session.hook_started_with_env = true
	if util.is_valid_buffer(session.bufnr) then
		vim.b[session.bufnr].opencode_hook_server = session.hook_server
		vim.b[session.bufnr].opencode_hook_token = session.hook_token
		vim.b[session.bufnr].opencode_hook_started_with_env = true
	end

	return {
		OPENCODE_NVIM_HOOK_TOKEN = session.hook_token,
		OPENCODE_NVIM_SERVER = server,
		OPENCODE_NVIM_SESSION_ID = tostring(session.id),
	}
end

local function remove_from_order(bufnr)
	for index = #state.opencode_session_order, 1, -1 do
		if state.opencode_session_order[index] == bufnr then
			table.remove(state.opencode_session_order, index)
		end
	end
end

local function append_to_order(bufnr)
	remove_from_order(bufnr)
	table.insert(state.opencode_session_order, bufnr)
end

local function sync_active_state(session)
	if session then
		agents.remember(session)
		state.opencode_active_buf = session.bufnr
		state.opencode_buf = session.bufnr
		state.opencode_job_id = session.job_id
		return
	end

	state.opencode_active_buf = nil
	state.opencode_buf = nil
	state.opencode_job_id = nil
end

local function write_session_task_vars(session)
	if not session or not util.is_valid_buffer(session.bufnr) then
		return
	end

	vim.b[session.bufnr].opencode_task_status = session.task_status
	vim.b[session.bufnr].opencode_task_started_at = session.task_started_at
	vim.b[session.bufnr].opencode_task_finished_at = session.task_finished_at
	vim.b[session.bufnr].opencode_task_updated_at = session.task_updated_at
	vim.b[session.bufnr].opencode_task_error = session.task_error
end

local function register_existing_buffer(bufnr)
	if not util.is_valid_buffer(bufnr) or vim.b[bufnr].opencode_chat ~= true then
		return nil
	end

	local id = vim.b[bufnr].opencode_session_id or state.next_opencode_session_id
	state.next_opencode_session_id = math.max(state.next_opencode_session_id, id + 1)

	local session = {
		id = id,
		bufnr = bufnr,
		cwd = vim.b[bufnr].opencode_cwd or vim.fn.getcwd(),
		backend = vim.b[bufnr].agent_backend or "opencode",
		project = vim.b[bufnr].agent_project,
		native_session_id = vim.b[bufnr].opencode_native_session_id,
		started_at = vim.b[bufnr].opencode_started_at or os.time(),
		job_id = vim.b[bufnr].opencode_job_id or vim.b[bufnr].terminal_job_id,
		exited = vim.b[bufnr].opencode_exited == true,
		exit_code = vim.b[bufnr].opencode_exit_code,
		task_error = vim.b[bufnr].opencode_task_error,
		task_finished_at = vim.b[bufnr].opencode_task_finished_at,
		task_monitor_ready_at = os.time(),
		task_started_at = vim.b[bufnr].opencode_task_started_at,
		task_status = vim.b[bufnr].opencode_task_status or "IDLE",
		task_updated_at = vim.b[bufnr].opencode_task_updated_at,
		hook_seen = vim.b[bufnr].opencode_hook_seen == true,
		hook_server = vim.b[bufnr].opencode_hook_server,
		hook_started_with_env = vim.b[bufnr].opencode_hook_started_with_env == true,
		hook_token = vim.b[bufnr].opencode_hook_token,
		launch_mode = vim.b[bufnr].opencode_launch_mode or "direct",
		external_attachment = vim.b[bufnr].opencode_external_attachment == true,
		tandem_configured = vim.b[bufnr].opencode_tandem_configured == true,
		tandem_root = vim.b[bufnr].opencode_tandem_root,
		launch_status = vim.b[bufnr].opencode_launch_status,
		herdr_agent_name = vim.b[bufnr].opencode_herdr_agent_name,
		herdr_host_pane_id = vim.b[bufnr].opencode_herdr_host_pane_id,
		herdr_pane_id = vim.b[bufnr].opencode_herdr_pane_id,
		herdr_route_path = vim.b[bufnr].opencode_herdr_route_path,
		herdr_tab_id = vim.b[bufnr].opencode_herdr_tab_id,
		herdr_workspace_id = vim.b[bufnr].opencode_herdr_workspace_id,
		title = vim.b[bufnr].opencode_title,
	}

	state.opencode_sessions[bufnr] = session
	append_to_order(bufnr)
	return session
end

local function session_for_buffer(bufnr)
	ensure_session_state()
	bufnr = tonumber(bufnr)
	if not bufnr then
		return nil
	end

	return state.opencode_sessions[bufnr] or register_existing_buffer(bufnr)
end

local function session_is_running(session)
	if session and session.launch_mode == "herdr" and session.launch_status == "starting" then
		return not session.exited and util.is_valid_buffer(session.bufnr)
	end
	if not session or session.exited or not util.is_valid_buffer(session.bufnr) or not session.job_id then
		return false
	end

	return vim.fn.jobwait({ session.job_id }, 0)[1] == -1
end

local function delete_session_buffer(bufnr)
	if util.is_valid_buffer(bufnr) then
		pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
	end
end

local function remove_session(bufnr, opts)
	opts = opts or {}
	local session = state.opencode_sessions[bufnr]

	if session and session.title_job_id then
		pcall(vim.fn.jobstop, session.title_job_id)
	end
	if session and session.title_output_path then
		pcall(vim.fn.delete, session.title_output_path)
	end
	if session and not opts.keep_native_owner then
		local key = native_key(session)
		if state.native_session_owners[key] == session then
			state.native_session_owners[key] = nil
		end
	end
	if session then
		stop_task_timer(session)
		stop_pending_paste_timer(session)
		stop_paste_ready_timer(session)
		session.pending_pastes = nil
	end

	state.opencode_sessions[bufnr] = nil
	remove_from_order(bufnr)

	if state.opencode_active_buf == bufnr or state.opencode_buf == bufnr then
		sync_active_state(nil)
	end

	if opts.delete_buffer and session then
		delete_session_buffer(bufnr)
	end
end

local function refresh_chat_panel()
	local ok, panel = pcall(require, "agents.chat_panel")
	if ok then
		panel.refresh_open()
	end
end

function stop_task_timer(session)
	if not session or not session.task_timer then
		return
	end

	pcall(session.task_timer.stop, session.task_timer)
	pcall(session.task_timer.close, session.task_timer)
	session.task_timer = nil
end

function stop_pending_paste_timer(session)
	if not session or not session.pending_paste_timer then
		return
	end

	pcall(session.pending_paste_timer.stop, session.pending_paste_timer)
	pcall(session.pending_paste_timer.close, session.pending_paste_timer)
	session.pending_paste_timer = nil
end

function stop_paste_ready_timer(session)
	if not session or not session.paste_ready_timer then
		return
	end

	pcall(session.paste_ready_timer.stop, session.paste_ready_timer)
	pcall(session.paste_ready_timer.close, session.paste_ready_timer)
	session.paste_ready_timer = nil
end

local function notify_task_completed(session, status)
	if not session or session.task_notified or not session.task_started_at then
		return
	end

	session.task_notified = true
	local level = status == "ERR" and vim.log.levels.WARN or vim.log.levels.INFO
	local label = status == "ERR" and "errored" or "completed"
	local elapsed = math.max((session.task_finished_at or os.time()) - session.task_started_at, 0)
	util.notify("Agent task " .. label .. ": " .. M.display_title(session) .. " (" .. elapsed .. "s)", level)
end

local function notify_task_waiting(session, reason, event_key)
	if not session then
		return
	end

	session.wait_notifications = session.wait_notifications or {}
	event_key = event_key or "unknown"
	if session.wait_notifications[event_key] then
		return
	end
	session.wait_notifications[event_key] = true

	local suffix = reason and reason ~= "" and (": " .. reason) or ""
	util.notify("Agent needs input: " .. M.display_title(session) .. suffix, vim.log.levels.WARN)
end

local function set_task_status(session, status, opts)
	opts = opts or {}
	if not session or (session.task_status == status and not opts.force) then
		return
	end

	local previous = session.task_status or "IDLE"
	session.task_status = status
	session.task_updated_at = os.time()
	session.task_error = opts.error

	if status == "RUN" then
		if opts.new_generation or not TASK_ACTIVE[previous] then
			session.task_started_at = session.task_updated_at
			session.task_finished_at = nil
			session.task_generation = (session.task_generation or 0) + 1
			session.task_notified = false
			session.wait_notifications = nil
		end
	elseif status == "WAIT" then
		stop_task_timer(session)
		if not session.task_started_at then
			session.task_started_at = session.task_updated_at
			session.task_generation = (session.task_generation or 0) + 1
			session.task_notified = false
		end
	elseif TASK_TERMINAL[status] then
		session.task_finished_at = session.task_updated_at
		stop_task_timer(session)
		if opts.notify and TASK_ACTIVE[previous] then
			notify_task_completed(session, status)
		end
	end

	write_session_task_vars(session)
	refresh_chat_panel()
end

local function mark_task_waiting(session, reason, event_key, opts)
	opts = opts or {}
	if not session or session.exited or not util.is_valid_buffer(session.bufnr) then
		return
	end

	set_task_status(session, "WAIT", { source = opts.source, force = opts.force })
	if opts.notify then
		notify_task_waiting(session, reason, event_key)
	end
end

local function schedule_task_done(session)
	if not session or session.hook_seen or session.task_status ~= "RUN" then
		return
	end

	stop_task_timer(session)
	local timer = (vim.uv or vim.loop).new_timer()
	if not timer then
		return
	end

	local bufnr = session.bufnr
	local generation = session.task_generation or 0
	session.task_timer = timer
	timer:start(constants.OPENCODE_CHAT_TASK_IDLE_MS, 0, function()
		vim.schedule(function()
			local current = state.opencode_sessions[bufnr]
			if not current or current.task_generation ~= generation or current.task_status ~= "RUN" then
				return
			end

			set_task_status(current, "DONE", { source = "quiet" })
		end)
	end)
end

local function mark_task_activity(session, opts)
	opts = opts or {}
	if not session or session.exited or not util.is_valid_buffer(session.bufnr) then
		return
	end

	if session.task_status == "WAIT" and not opts.force then
		return
	end

	if (session.task_monitor_ready_at or session.started_at or os.time()) > os.time() and not opts.force then
		return
	end

	set_task_status(session, "RUN", { source = opts.source, new_generation = opts.new_generation })
	schedule_task_done(session)
end

local function send_paste_payload(session, text)
	if not session_is_running(session) then
		return false
	end

	local payload = text:gsub("\r\n", "\n"):gsub("\r", "\n")
	mark_task_activity(session, { force = true, source = "paste" })
	vim.api.nvim_chan_send(session.job_id, "\027[200~" .. payload .. "\027[201~\r")
	return true
end

local function flush_pending_pastes(session)
	if not session or not session.pending_pastes or #session.pending_pastes == 0 then
		return
	end
	if not session_is_running(session) then
		return
	end

	local pending = session.pending_pastes
	session.pending_pastes = {}
	for _, text in ipairs(pending) do
		send_paste_payload(session, text)
	end
end

local function schedule_pending_paste_fallback(session)
	if not session or session.pending_paste_timer then
		return
	end

	local timer = (vim.uv or vim.loop).new_timer()
	if not timer then
		return
	end

	local bufnr = session.bufnr
	session.pending_paste_timer = timer
	timer:start(PENDING_PASTE_FALLBACK_MS, 0, function()
		vim.schedule(function()
			local current = state.opencode_sessions[bufnr]
			if not current then
				return
			end

			stop_pending_paste_timer(current)
			mark_paste_ready(current)
		end)
	end)
end

local function queue_paste(session, text)
	session.pending_pastes = session.pending_pastes or {}
	table.insert(session.pending_pastes, text)
	if session.job_id then
		schedule_pending_paste_fallback(session)
	end
	if session.paste_ready then
		flush_pending_pastes(session)
	end
end

function mark_paste_ready(session)
	if not session or session.paste_ready then
		return
	end

	if session.pending_route then
		-- The paste fallback timer alone is not evidence of an attachment.
		if not session.attachment_output or not herdr.confirm_attachment(session) then
			return
		end
		session.launch_status = "attached"
		vim.b[session.bufnr].opencode_launch_status = session.launch_status
	end
	session.paste_ready = true
	stop_pending_paste_timer(session)
	stop_paste_ready_timer(session)
	flush_pending_pastes(session)
end

local function schedule_paste_ready(bufnr)
	local session = state.opencode_sessions[bufnr]
	if not session or session.paste_ready then
		return
	end

	stop_paste_ready_timer(session)
	local timer = (vim.uv or vim.loop).new_timer()
	if not timer then
		mark_paste_ready(session)
		return
	end

	session.paste_ready_timer = timer
	timer:start(PASTE_READY_DEFER_MS, 0, function()
		vim.schedule(function()
			local current = state.opencode_sessions[bufnr]
			if not current then
				return
			end

			stop_paste_ready_timer(current)
			mark_paste_ready(current)
		end)
	end)
end

local function attach_task_monitor(session)
	if not session or session.task_monitor_attached or not util.is_valid_buffer(session.bufnr) then
		return
	end

	session.task_monitor_attached = true
	local ok = pcall(vim.api.nvim_buf_attach, session.bufnr, false, {
		on_lines = function(_, bufnr)
			vim.schedule(function()
				local current = state.opencode_sessions[bufnr]
				if current and current.pending_route then
					current.attachment_output = true
				end
				schedule_paste_ready(bufnr)
				if current and not current.hook_seen then
					mark_task_activity(current, { source = "terminal" })
				end
			end)
		end,
		on_detach = function(_, bufnr)
			local current = state.opencode_sessions[bufnr]
			if current then
				current.task_monitor_attached = false
			end
		end,
	})
	if not ok then
		session.task_monitor_attached = false
	end
end

local function lower_text(value)
	return tostring(value or ""):lower()
end

local function message_needs_user_input(message)
	local lower = lower_text(message)
	if lower == "" then
		return false
	end

	for _, pattern in ipairs(ASKING_PATTERNS) do
		if lower:find(pattern, 1, true) then
			return true
		end
	end

	for _, pattern in ipairs(OPTIONAL_PATTERNS) do
		if lower:find(pattern, 1, true) then
			return false
		end
	end

	local last_line = ""
	for line in tostring(message):gmatch("[^\r\n]+") do
		local trimmed = util.trim_whitespace(line)
		if trimmed ~= "" then
			last_line = trimmed
		end
	end
	local last_lower = lower_text(last_line)
	if last_lower:match("%?%s*$") then
		return (
			last_lower:match("^do you ")
			or last_lower:match("^which ")
			or last_lower:match("^what ")
			or last_lower:match("^how ")
			or last_lower:match("^can you ")
			or last_lower:match("^could you ")
			or last_lower:match("^would you ")
			or last_lower:match("^please ")
		) ~= nil
	end

	return false
end

local function hook_event_key(event)
	local hook_event_name = event.hook_event_name or "hook"
	if event.tool_use_id and event.tool_use_id ~= "" then
		return hook_event_name .. ":" .. event.tool_use_id
	end
	if event.turn_id and event.turn_id ~= "" then
		return hook_event_name .. ":" .. event.turn_id
	end

	return hook_event_name .. ":" .. vim.fn.sha256(vim.json.encode(event))
end

local function approval_wait_reason(event)
	local tool_name = event.tool_name or "tool"
	local description = nil
	if type(event.tool_input) == "table" then
		description = event.tool_input.description or event.tool_input.command
	end
	description = util.trim_whitespace(description)
	if description ~= "" then
		return tool_name .. " approval: " .. util.trim_display(description, 80)
	end

	return tool_name .. " approval"
end

local function session_for_hook_id(id)
	id = tonumber(id)
	if not id then
		return nil
	end

	for _, session in pairs(state.opencode_sessions or {}) do
		if session.id == id then
			return session
		end
	end

	return nil
end

local function handle_decoded_hook_event(decoded)
	local first_newline = decoded:find("\n", 1, true)
	if not first_newline then
		return false
	end
	local second_newline = decoded:find("\n", first_newline + 1, true)
	if not second_newline then
		return false
	end

	local session_id = decoded:sub(1, first_newline - 1)
	local token = decoded:sub(first_newline + 1, second_newline - 1)
	local event_json = decoded:sub(second_newline + 1)
	if token ~= state.opencode_hook_token then
		return false
	end

	local ok, event = pcall(vim.json.decode, event_json)
	if not ok or type(event) ~= "table" then
		return false
	end

	local session = session_for_hook_id(session_id)
	if not session or session.hook_token ~= token then
		return false
	end
	if event.backend and event.backend ~= (session.backend or "opencode") then
		return false
	end

	session.hook_seen = true
	session.hook_last_event_at = os.time()
	if util.is_valid_buffer(session.bufnr) then
		vim.b[session.bufnr].opencode_hook_seen = true
	end

	local event_name = event.hook_event_name
	if event.session_id then
		local changed = session.native_session_id ~= event.session_id
		session.native_session_id = event.session_id
		session.native_session_path = event.session_path or session.native_session_path
		vim.b[session.bufnr].opencode_native_session_id = event.session_id
		if changed then
			agents.remember_native(session)
		end
	end
	if event_name == "SessionStart" then
		mark_paste_ready(session)
	elseif event_name == "SessionShutdown" then
		session.paste_ready = false
	elseif event_name == "PermissionRequest" then
		mark_task_waiting(
			session,
			approval_wait_reason(event),
			hook_event_key(event),
			{ source = "hook", force = true, notify = true }
		)
	elseif event_name == "Error" then
		set_task_status(session, "ERR", { source = "hook", error = event.error, notify = true })
	elseif event_name == "Stop" then
		local message = event.last_assistant_message
		if message_needs_user_input(message) then
			mark_task_waiting(
				session,
				"question",
				hook_event_key(event),
				{ source = "hook", force = true, notify = true }
			)
		else
			set_task_status(session, "DONE", { source = "hook", notify = true })
		end
	elseif event_name == "UserPromptSubmit" then
		mark_task_activity(session, { force = true, source = "hook", new_generation = true })
	elseif event_name == "PostToolUse" then
		mark_task_activity(session, { force = true, source = "hook" })
	end

	return true
end

function M.handle_hook_event(encoded)
	ensure_session_state()
	local ok, decoded = pcall(vim.base64.decode, tostring(encoded or ""))
	if not ok or type(decoded) ~= "string" then
		return false
	end

	return handle_decoded_hook_event(decoded)
end

if vim.g.opencode_chat_test then
	M._test = {
		mark_task_activity = mark_task_activity,
		mark_task_waiting = mark_task_waiting,
		message_needs_user_input = message_needs_user_input,
		set_task_status = set_task_status,
	}
end

local function newest_live_session()
	for index = #state.opencode_session_order, 1, -1 do
		local session = session_for_buffer(state.opencode_session_order[index])
		if session_is_running(session) and selected_target(session) then
			return session
		end
	end

	return nil
end

---Removes deleted Agent chat sessions from the registry.
function M.cleanup()
	ensure_session_state()
	local order = vim.list_extend({}, state.opencode_session_order)

	for _, bufnr in ipairs(order) do
		local session = state.opencode_sessions[bufnr]
		if not session or not util.is_valid_buffer(bufnr) then
			remove_session(bufnr, { delete_buffer = util.is_valid_buffer(bufnr) })
		elseif session_is_running(session) then
			attach_task_monitor(session)
		end
	end

	if state.opencode_active_buf and not session_is_running(session_for_buffer(state.opencode_active_buf)) then
		sync_active_state(nil)
	end
end

---Returns true when the given Agent job is active.
---
---@param bufnr? integer target buffer; defaults to the active Agent target.
---@return boolean
function M.is_running(bufnr)
	local session = session_for_buffer(bufnr or state.opencode_active_buf)
	return session_is_running(session)
end

---Returns the current active Agent chat session, if one is live.
---
---@return table|nil
function M.active_session()
	M.cleanup()

	local session = session_for_buffer(agents.last(agents.project(), agents.get()) or state.opencode_active_buf)
	if session_is_running(session) and selected_target(session) then
		sync_active_state(session)
		return session
	end

	session = newest_live_session()
	if session then
		sync_active_state(session)
		return session
	end

	sync_active_state(nil)
	return nil
end

---@return integer|nil
function M.active_bufnr()
	local session = M.active_session()
	return session and session.bufnr or nil
end

---Returns Agent chat sessions, newest first.
---
---@return table[]
function M.list()
	M.cleanup()

	local sessions = {}
	for index = #state.opencode_session_order, 1, -1 do
		local session = session_for_buffer(state.opencode_session_order[index])
		if session and util.is_valid_buffer(session.bufnr) then
			table.insert(sessions, session)
		end
	end

	return sessions
end

---@param bufnr integer
---@return table|nil
function M.session(bufnr)
	return session_for_buffer(bufnr)
end

---@param session table|integer|nil
---@return string
function M.display_title(session)
	if type(session) ~= "table" then
		session = session_for_buffer(session)
	end
	if not session then
		return "Agent chat"
	end

	local title = session.title and session.title ~= "" and session.title or ("Chat #" .. session.id)
	if session.title_status == "naming" then
		return title .. " (naming...)"
	end
	if session.title_status == "failed" then
		return title .. " (title failed)"
	end

	return title
end

---@param session table|integer|nil
---@return string
function M.task_status_label(session)
	if type(session) ~= "table" then
		session = session_for_buffer(session)
	end
	if not session then
		return "IDLE"
	end

	if session.exited and session.exit_code ~= nil and session.exit_code ~= 0 then
		return "ERR"
	end
	if session.task_status and session.task_status ~= "" then
		return session.task_status
	end

	return "IDLE"
end

---@param session table|integer|nil
---@return string
function M.task_status_highlight(session)
	local label = M.task_status_label(session)
	if label == "DONE" then
		return "DiagnosticOk"
	end
	if label == "ERR" then
		return "DiagnosticError"
	end
	if label == "WAIT" then
		return "DiagnosticWarn"
	end
	if label == "RUN" then
		return "DiagnosticInfo"
	end

	return "Comment"
end

---@param session table|integer|nil
---@return string
function M.ipc_status_label(session)
	if type(session) ~= "table" then
		session = session_for_buffer(session)
	end
	if not session then
		return "NOIPC"
	end
	if session.external_attachment then
		return "UNAVAIL"
	end
	if not session.hook_started_with_env then
		return "RESTART"
	end
	if not server_is_listening(session.hook_server) then
		return "DOWN"
	end
	if session.hook_seen then
		return "SEEN"
	end

	return "READY"
end

function M.ipc_status_highlight(session)
	local label = M.ipc_status_label(session)
	if label == "SEEN" or label == "READY" then
		return "DiagnosticOk"
	end
	if label == "DOWN" or label == "RESTART" then
		return "DiagnosticWarn"
	end

	return "Comment"
end

---Stores the current non-Agent buffer as the previous buffer to return to later.
function M.remember_previous_buffer()
	local current = vim.api.nvim_get_current_buf()
	if util.is_valid_buffer(current) and not util.is_opencode_buffer(current) then
		state.previous_buf = current
	end
end

---Finds a fallback buffer to switch back to when the previous buffer is unavailable.
local function find_fallback_buffer()
	local alternate = vim.fn.bufnr("#")
	if alternate > 0 and util.is_valid_buffer(alternate) and not util.is_opencode_buffer(alternate) then
		return alternate
	end

	for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
		if not util.is_opencode_buffer(bufnr) and vim.bo[bufnr].buflisted and vim.api.nvim_buf_is_loaded(bufnr) then
			return bufnr
		end
	end

	return nil
end

---Switches the current window to the previously focused buffer, or a fallback buffer.
function M.switch_to_previous_buffer()
	if util.is_valid_buffer(state.previous_buf) and not util.is_opencode_buffer(state.previous_buf) then
		vim.api.nvim_set_current_buf(state.previous_buf)
		return
	end

	local fallback = find_fallback_buffer()
	if fallback then
		vim.api.nvim_set_current_buf(fallback)
	end
end

---Makes a live Agent buffer the active send target.
---
---@param bufnr integer
---@return boolean
function M.activate_buffer(bufnr)
	local session = session_for_buffer(bufnr)
	if not session_is_running(session) then
		return false
	end

	session.last_active_at = os.time()
	if agents.get(session.project) ~= (session.backend or "opencode") then
		agents.set(session.backend or "opencode", session.project)
	end
	sync_active_state(session)
	return true
end

local function title_slug(title)
	local slug = tostring(title or ""):lower()
	slug = slug:gsub("[^a-z0-9]+", "-"):gsub("^-+", ""):gsub("-+$", "")
	if slug == "" then
		return "chat"
	end

	return slug:sub(1, 48):gsub("-+$", "")
end

local function clean_title(title)
	title = tostring(title or ""):gsub("[%c\r\n]+", " ")
	title = title:gsub("^%s*#+%s*", "")
	title = title:gsub("^%s*[Tt]itle:%s*", "")
	title = title:gsub("^%s*[\"'`]+", "")
	title = title:gsub("[\"'`]+%s*$", "")
	title = util.trim_whitespace(title):gsub("%s+", " ")
	if #title > 48 then
		title = util.trim_whitespace(title:sub(1, 48):gsub("%s+%S*$", ""))
	end

	return title
end

local function opencode_buffer_name(id, title)
	if title and title ~= "" then
		return constants.OPENCODE_BUF_NAME .. "/" .. id .. "/" .. title_slug(title)
	end

	return constants.OPENCODE_BUF_NAME .. "/" .. id
end

local function delete_stale_terminal_buffer(original_name, live_bufnr)
	if not original_name or original_name == "" or not original_name:match("^term://") then
		return
	end

	local stale_bufnr = vim.fn.bufnr(original_name)
	if stale_bufnr <= 0 or stale_bufnr == live_bufnr or not util.is_valid_buffer(stale_bufnr) then
		return
	end
	if vim.api.nvim_buf_is_loaded(stale_bufnr) or vim.bo[stale_bufnr].buflisted then
		return
	end
	if vim.api.nvim_buf_get_name(stale_bufnr) ~= original_name then
		return
	end

	pcall(vim.api.nvim_buf_delete, stale_bufnr, { force = true })
end

---@param bufnr integer
---@param title string
---@return boolean
function M.set_title(bufnr, title)
	local session = session_for_buffer(bufnr)
	title = clean_title(title)
	if not session or title == "" or not util.is_valid_buffer(session.bufnr) then
		return false
	end

	session.title = title
	session.title_status = nil
	session.title_error = nil
	vim.b[session.bufnr].opencode_title = title
	pcall(vim.api.nvim_buf_set_name, session.bufnr, opencode_buffer_name(session.id, title))
	if session.launch_mode == "herdr" then
		herdr.rename_tab(session, title)
	end
	return true
end

function recent_scrollback(bufnr, max_lines)
	local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
	if #lines > max_lines then
		local trimmed = {}
		for index = #lines - max_lines + 1, #lines do
			table.insert(trimmed, lines[index])
		end
		lines = trimmed
	end

	return lines
end

local function has_content(lines)
	for _, line in ipairs(lines) do
		if util.trim_whitespace(line) ~= "" then
			return true
		end
	end

	return false
end

local function title_prompt(session, lines)
	return table.concat({
		"Generate a short descriptive title for this Agent chat.",
		"Output only the title.",
		"Use 2 to 6 words.",
		"Use plain ASCII.",
		"Do not use quotes, markdown, trailing punctuation, or explanations.",
		"",
		"Workspace: " .. (session.cwd or ""),
		"",
		"Recent terminal scrollback:",
		"```",
		table.concat(lines, "\n"),
		"```",
	}, "\n")
end

local function collect_job_data(target, data)
	if not data then
		return
	end

	for _, line in ipairs(data) do
		if line ~= "" then
			table.insert(target, line)
		end
	end
end

local function title_from_output(output_path, stdout_lines)
	local lines = {}
	if vim.fn.filereadable(output_path) == 1 then
		lines = vim.fn.readfile(output_path)
	else
		lines = stdout_lines
	end

	return clean_title(table.concat(lines, "\n"))
end

---@param bufnr integer
---@return boolean
function M.generate_title(bufnr)
	local owner = session_for_buffer(bufnr)
	local id = owner and owner.backend or "opencode"
	if vim.fn.executable(id) ~= 1 then
		util.notify(id .. " executable was not found on PATH", vim.log.levels.ERROR)
		return false
	end

	local session = session_for_buffer(bufnr)
	if not session_is_running(session) then
		util.notify("Agent target buffer is not live", vim.log.levels.WARN)
		return false
	end
	if session.title_status == "naming" then
		util.notify("Agent chat title is already being generated", vim.log.levels.WARN)
		return false
	end

	local lines = recent_scrollback(session.bufnr, 200)
	if not has_content(lines) then
		util.notify("No Agent scrollback to name", vim.log.levels.WARN)
		return false
	end

	session.title_status = "naming"
	session.title_error = nil
	session.title_job_id = backend.generate(title_prompt(session, lines), session.cwd, function(code, output, err)
		if state.opencode_sessions[bufnr] ~= session then
			return
		end
		session.title_job_id = nil
		if code == 0 and M.set_title(bufnr, output) then
			util.notify("Named Agent chat: " .. session.title)
		else
			session.title_status = "failed"
			session.title_error = err
			util.notify("Failed to name Agent chat", vim.log.levels.WARN)
		end
		refresh_chat_panel()
	end, id == "opencode" and constants.OPENCODE_TITLE_MODEL or nil, id)
	refresh_chat_panel()
	return session.title_job_id ~= nil
end

local function initialize_chat_buffer(session)
	local buf = session.bufnr
	state.opencode_sessions[buf] = session
	append_to_order(buf)

	vim.bo[buf].buflisted = true
	vim.bo[buf].bufhidden = "hide"
	vim.bo[buf].swapfile = false
	vim.bo[buf].filetype = "opencode"
	vim.b[buf].opencode_chat = true
	vim.b[buf].agent_backend = session.backend or "opencode"
	vim.b[buf].agent_project = session.project
	vim.b[buf].opencode_session_id = session.id
	vim.b[buf].opencode_native_session_id = session.native_session_id
	vim.b[buf].opencode_cwd = session.cwd
	vim.b[buf].opencode_started_at = session.started_at
	vim.b[buf].opencode_external_attachment = session.external_attachment == true
	vim.b[buf].opencode_tandem_configured = session.tandem_configured == true
	vim.b[buf].opencode_tandem_root = session.tandem_root
	vim.b[buf].opencode_launch_mode = session.launch_mode
	vim.b[buf].opencode_launch_status = session.launch_status
	vim.b[buf].opencode_herdr_agent_name = session.herdr_agent_name
	vim.b[buf].opencode_herdr_host_pane_id = session.herdr_host_pane_id
	vim.b[buf].opencode_herdr_pane_id = session.herdr_pane_id
	vim.b[buf].opencode_herdr_route_path = session.herdr_route_path
	vim.b[buf].opencode_herdr_tab_id = session.herdr_tab_id
	vim.b[buf].opencode_herdr_workspace_id = session.herdr_workspace_id
	write_session_task_vars(session)
	pcall(vim.api.nvim_buf_set_name, buf, opencode_buffer_name(session.id))
	pcall(vim.api.nvim_buf_set_extmark, buf, CHAT_HELP_NAMESPACE, 0, 0, {
		virt_lines = { { { CHAT_HELP, "Comment" } } },
		virt_lines_above = true,
	})
end

local function write_herdr_buffer_vars(session)
	if not session or not util.is_valid_buffer(session.bufnr) then
		return
	end
	vim.b[session.bufnr].opencode_external_attachment = session.external_attachment == true
	vim.b[session.bufnr].opencode_tandem_configured = session.tandem_configured == true
	vim.b[session.bufnr].opencode_tandem_root = session.tandem_root
	vim.b[session.bufnr].opencode_launch_mode = session.launch_mode
	vim.b[session.bufnr].opencode_launch_status = session.launch_status
	vim.b[session.bufnr].opencode_herdr_agent_name = session.herdr_agent_name
	vim.b[session.bufnr].opencode_herdr_host_pane_id = session.herdr_host_pane_id
	vim.b[session.bufnr].opencode_herdr_pane_id = session.herdr_pane_id
	vim.b[session.bufnr].opencode_herdr_route_path = session.herdr_route_path
	vim.b[session.bufnr].opencode_herdr_tab_id = session.herdr_tab_id
	vim.b[session.bufnr].opencode_herdr_workspace_id = session.herdr_workspace_id
end

local function finish_chat_exit(session, code)
	if not session then
		return
	end
	session.exited = true
	session.exit_code = code
	session.job_id = nil
	if util.is_valid_buffer(session.bufnr) then
		vim.b[session.bufnr].opencode_exited = true
		vim.b[session.bufnr].opencode_exit_code = code
		vim.b[session.bufnr].opencode_job_id = nil
	end
	stop_pending_paste_timer(session)
	stop_paste_ready_timer(session)
	if session.pending_pastes and #session.pending_pastes > 0 then
		session.pending_pastes = nil
		util.notify("Agent chat exited before pending prompt could be sent", vim.log.levels.WARN)
	end
	if TASK_ACTIVE[session.task_status] then
		set_task_status(session, code == 0 and "DONE" or "ERR", {
			error = code == 0 and nil or ("exit code " .. code),
		})
	elseif code ~= 0 then
		set_task_status(session, "ERR", { error = "exit code " .. code })
	end
	if state.opencode_active_buf == session.bufnr then
		sync_active_state(nil)
	end
	if
		code ~= 0
		and not session.hook_seen
		and session.switch_previous
		and agents.revision(session.project) == session.switch_revision
	then
		agents.set(session.switch_previous, session.project)
		M.active_session()
	end
	refresh_chat_panel()
end

local function finish_terminal_start(session, job_id, original_terminal_name)
	session.job_id = job_id
	session.launch_status = session.pending_route and "attaching"
		or (session.launch_mode == "herdr" and "attached" or "direct")
	session.paste_ready = false
	if util.is_valid_buffer(session.bufnr) then
		delete_stale_terminal_buffer(original_terminal_name, session.bufnr)
		pcall(vim.api.nvim_buf_set_name, session.bufnr, opencode_buffer_name(session.id, session.title))
		vim.bo[session.bufnr].filetype = "opencode"
		vim.b[session.bufnr].opencode_job_id = job_id
		vim.b[session.bufnr].opencode_launch_status = session.launch_status
	end
	attach_task_monitor(session)
	if session.pending_route or (session.pending_pastes and #session.pending_pastes > 0) then
		schedule_pending_paste_fallback(session)
	end
	if vim.api.nvim_get_current_buf() == session.bufnr then
		M.activate_buffer(session.bufnr)
		vim.cmd("startinsert")
	end
	refresh_chat_panel()
end

local function start_direct_chat(session, hook_env)
	local term_buf = session.bufnr
	local original_terminal_name = vim.api.nvim_buf_get_name(term_buf)
	local command = backend.interactive_args(session)
	local job_id
	vim.api.nvim_buf_call(term_buf, function()
		job_id = vim.fn.jobstart(command, {
			cwd = session.cwd,
			env = vim.tbl_extend("force", session.tandem_env, hook_env),
			term = true,
			on_exit = function(exited_job_id, code)
				if state.opencode_deleted_jobs[exited_job_id] then
					state.opencode_deleted_jobs[exited_job_id] = nil
					return
				end
				vim.schedule(function()
					local current = state.opencode_sessions[term_buf]
					if current and current.job_id == exited_job_id then
						finish_chat_exit(current, code)
						util.notify(
							"Agent chat #" .. current.id .. " exited with code " .. code,
							code == 0 and vim.log.levels.INFO or vim.log.levels.WARN
						)
					end
				end)
			end,
		})
	end)
	if job_id <= 0 then
		return false
	end
	finish_terminal_start(session, job_id, original_terminal_name)
	return true
end

handle_herdr_attachment_exit = function(session, exited_job_id, code)
	if state.opencode_deleted_jobs[exited_job_id] then
		state.opencode_deleted_jobs[exited_job_id] = nil
		return
	end

	vim.schedule(function()
		local current = state.opencode_sessions[session.bufnr]
		if not current or current.job_id ~= exited_job_id then
			return
		end
		current.job_id = nil
		current.paste_ready = false
		if util.is_valid_buffer(current.bufnr) then
			vim.b[current.bufnr].opencode_job_id = nil
		end
		herdr.agent_exists(current.herdr_agent_name, function(exists)
			local latest = state.opencode_sessions[current.bufnr]
			if not latest or latest ~= current or latest.job_id ~= nil then
				return
			end
			if exists then
				latest.launch_status = "detached"
				write_herdr_buffer_vars(latest)
				if state.opencode_active_buf == latest.bufnr then
					sync_active_state(nil)
				end
				util.notify("Detached from " .. latest.herdr_agent_name)
				refresh_chat_panel()
				return
			end

			local was_active = state.opencode_active_buf == latest.bufnr
			local label = M.display_title(latest)
			latest.launch_status = "exited"
			write_herdr_buffer_vars(latest)
			finish_chat_exit(latest, code)
			-- The lifecycle shim normally closes the backing pane. This quiet retry
			-- covers shim startup failures and is harmless when it is already gone.
			if not latest.external_attachment then
				herdr.close_pane(latest)
				herdr.remove_route(latest)
			end
			remove_session(latest.bufnr, { delete_buffer = true })
			if was_active then
				sync_active_state(newest_live_session())
			end
			util.notify("Agent chat exited: " .. label, code == 0 and vim.log.levels.INFO or vim.log.levels.WARN)
			refresh_chat_panel()
		end)
	end)
end

local function start_herdr_attachment(session)
	local original_terminal_name = vim.api.nvim_buf_get_name(session.bufnr)
	local job_id, err = herdr.attach(session, function(exited_job_id, code)
		handle_herdr_attachment_exit(session, exited_job_id, code)
	end)
	if not job_id then
		return false, err
	end
	finish_terminal_start(session, job_id, original_terminal_name)
	write_herdr_buffer_vars(session)
	return true
end

if vim.g.opencode_chat_test then
	M._test.handle_herdr_attachment_exit = handle_herdr_attachment_exit
	M._test.initialize_chat_buffer = initialize_chat_buffer
	M._test.chat_help_namespace = CHAT_HELP_NAMESPACE
end

local function fail_herdr_launch(session, message)
	herdr.remove_route(session)
	remove_session(session.bufnr, { delete_buffer = true })
	if session.switch_previous and agents.revision(session.project) == session.switch_revision then
		agents.set(session.switch_previous, session.project)
		M.active_session()
	end
	util.notify(
		"Failed to start " .. (session.backend or "opencode") .. " in Herdr: " .. tostring(message),
		vim.log.levels.ERROR
	)
	refresh_chat_panel()
end

local function start_herdr_chat(session)
	util.notify("Opening an agent split and waiting for the agent to become ready...")
	herdr.create_backing_agent(session, {
		on_error = function(_, message)
			fail_herdr_launch(session, message)
		end,
		on_success = function()
			if not state.opencode_sessions[session.bufnr] then
				herdr.close_pane(session)
				return
			end
			write_herdr_buffer_vars(session)
			if not start_herdr_attachment(session) then
				herdr.close_pane(session)
				fail_herdr_launch(session, "could not attach the Neovim terminal")
				return
			end
			util.notify("Agent is ready; returned to the Neovim pane")
		end,
	})
end

local function new_session(buf, cwd)
	local id = state.next_opencode_session_id
	state.next_opencode_session_id = id + 1
	return {
		id = id,
		bufnr = buf,
		cwd = cwd or vim.fn.getcwd(),
		started_at = os.time(),
		job_id = nil,
		exited = false,
		exit_code = nil,
		paste_ready = false,
		task_status = "IDLE",
		task_generation = 0,
		task_monitor_ready_at = os.time() + 5,
		launch_mode = "direct",
		launch_status = "starting",
	}
end

---Starts a new Agent terminal buffer and begins the interactive session.
---opts.transport defaults to "auto" (Herdr when available); "direct" always
---runs in a Neovim terminal without creating a Herdr backing agent/pane.
---
---@return table|nil session when Agent starts successfully.
function M.create(opts)
	opts = opts or {}
	local id, cwd, project = opts.backend or agents.get(), opts.cwd or vim.fn.getcwd(), opts.project or agents.project()
	if vim.fn.executable(id) ~= 1 then
		util.notify(id .. " executable was not found on PATH", vim.log.levels.ERROR)
		return nil
	end
	local config, err, root = tandem.config(cwd, false)
	if not config then
		util.notify(err, vim.log.levels.ERROR)
		return nil
	end
	local launch_env, env_error = backend.environment(config, { root = root, backend = id })
	if not launch_env then
		util.notify(env_error, vim.log.levels.ERROR)
		return nil
	end
	launch_env.PWD = cwd

	M.cleanup()
	local buf
	if opts.background then
		buf = vim.api.nvim_create_buf(true, false)
	else
		M.remember_previous_buffer()
		vim.cmd("enew")
		buf = vim.api.nvim_get_current_buf()
	end
	local session = new_session(buf, cwd)
	session.backend, session.project = id, project
	session.native_session_id = opts.native_session_id
	session.switch_previous, session.switch_revision = opts.switch_previous, opts.switch_revision
	session.tandem_env = launch_env
	session.tandem_configured = true
	session.tandem_root = root
	local hook_env = session_hook_env(session) or {}
	hook_env.OPENCODE_THREAD_ID = ""

	if opts.transport ~= "direct" and herdr.available() then
		if not herdr.prepare(session) then
			delete_session_buffer(session.bufnr)
			util.notify("Failed to create Agent Herdr routing state", vim.log.levels.ERROR)
			return nil
		end
	end

	initialize_chat_buffer(session)
	if not opts.background then
		-- Select immediately: asynchronous startup may finish after the user
		-- has returned to a source buffer. Sends should queue on this chat.
		sync_active_state(session)
	end
	if session.launch_mode == "herdr" then
		start_herdr_chat(session)
	elseif not start_direct_chat(session, hook_env) then
		remove_session(session.bufnr, { delete_buffer = true })
		util.notify("Failed to start Agent chat", vim.log.levels.ERROR)
		return nil
	end

	return session
end

---Find the interactive owner, including a detached backing agent.
function M.native_session_owner(opts)
	ensure_session_state()
	local key = native_key(opts)
	local remembered = state.native_session_owners[key]
	if remembered then
		if not remembered.exited and (remembered.launch_status == "detached" or session_is_running(remembered)) then
			return remembered
		end
		state.native_session_owners[key] = nil
	end
	for _, session in pairs(state.opencode_sessions) do
		if
			native_key(session) == key
			and not session.exited
			and (session.launch_status == "detached" or session_is_running(session))
		then
			return session
		end
	end
end

---Check detached ownership asynchronously before allowing another writer.
function M.with_native_session_owner(opts, callback)
	local owner = M.native_session_owner(opts)
	if not owner or owner.launch_status ~= "detached" then
		callback(owner)
		return
	end
	herdr.agent_exists(owner.herdr_agent_name, function(exists)
		if not exists then
			owner.exited = true
			state.native_session_owners[native_key(opts)] = nil
		end
		callback(exists and owner or nil)
	end)
end

---Resume exactly this conversation in the regular <leader>aa Agent terminal.
function M.open_native_session(opts)
	local id = opts.backend or "opencode"
	if not agents.valid(id) or type(opts.native_session_id) ~= "string" or opts.native_session_id == "" then
		util.notify("No resumable Agent session was captured", vim.log.levels.WARN)
		return false
	end
	local owner = M.native_session_owner(opts)
	if owner then
		if owner.launch_status == "detached" then
			if owner.native_attach_pending then
				return true
			end
			owner.native_attach_pending = true
			M.attach_agent(owner.herdr_agent_name, function(restored)
				owner.native_attach_pending = nil
				if restored then
					restored.native_session_id = opts.native_session_id
					vim.b[restored.bufnr].opencode_native_session_id = opts.native_session_id
					state.native_session_owners[native_key(opts)] = restored
					M.focus(restored.bufnr)
				end
			end, {
				backend = id,
				name = owner.herdr_agent_name,
				pane_id = owner.herdr_pane_id,
				workspace_id = owner.herdr_workspace_id,
			})
			return true
		end
		-- Reuse an already visible terminal rather than showing a second view
		-- in the result window. Remember the result before changing windows.
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if vim.api.nvim_win_get_buf(win) == owner.bufnr then
				M.remember_previous_buffer()
				vim.api.nvim_set_current_win(win)
				break
			end
		end
		return M.focus(owner.bufnr)
	end
	local project = opts.project or agents.project()
	local previous = agents.get(project)
	local session = M.create({
		backend = id,
		cwd = opts.cwd,
		project = project,
		native_session_id = opts.native_session_id,
		background = true,
		transport = "direct",
	})
	if not session then
		return false
	end
	state.native_session_owners[native_key(opts)] = session
	local focused = M.focus(session.bufnr)
	if focused and previous ~= id then
		session.switch_previous = previous
		session.switch_revision = agents.revision(project)
	end
	return focused
end

function M.switch_backend(id)
	if not agents.valid(id) then
		util.notify("Usage: AgentBackend [opencode|pi]", vim.log.levels.WARN)
		return false
	end
	if vim.fn.executable(id) ~= 1 then
		util.notify(id .. " executable was not found on PATH", vim.log.levels.ERROR)
		return false
	end
	local project, previous = agents.project(), agents.get()
	agents.set(id, project)
	local revision = agents.revision(project)
	local session = M.active_session()
	if session then
		return M.focus(session.bufnr)
	end
	-- Restore a detached managed session before creating a new conversation.
	local remembered = attachment.load(project, id)
	if remembered then
		M.attach_agent(remembered.name, function(restored)
			if not restored and agents.revision(project) == revision then
				agents.set(previous, project)
			end
		end, remembered)
		return true
	end
	session = M.create({
		backend = id,
		project = project,
		native_session_id = agents.resume(project, id),
		switch_previous = previous,
		switch_revision = revision,
	})
	if not session then
		agents.set(previous, project)
		M.active_session()
		return false
	end
	return true
end

---Disconnect only the terminal client; the backing agent remains alive.
function M.detach(bufnr)
	local session = session_for_buffer(bufnr)
	if not session or session.launch_mode ~= "herdr" then
		return false
	end
	if session.launch_status == "starting" then
		util.notify("Wait for agent startup before detaching", vim.log.levels.WARN)
		return false
	end
	local was_active = state.opencode_active_buf == session.bufnr
	if session.job_id then
		state.opencode_deleted_jobs[session.job_id] = true
		pcall(vim.fn.jobstop, session.job_id)
	end
	session.launch_status = "detached"
	if session.native_session_id then
		state.native_session_owners[native_key(session)] = session
	end
	remove_session(session.bufnr, { delete_buffer = true, keep_native_owner = true })
	if was_active then
		sync_active_state(newest_live_session())
	end
	refresh_chat_panel()
	return true
end

---@param bufnr integer
---@return boolean
function M.delete_buffer(bufnr)
	local session = session_for_buffer(bufnr)
	if not session then
		util.notify("Agent chat buffer not found", vim.log.levels.WARN)
		return false
	end

	if session.external_attachment then
		return M.detach(bufnr)
	end
	local was_active = state.opencode_active_buf == session.bufnr
	if session.launch_mode == "herdr" then
		if session.launch_status == "closing" then
			return false
		end
		session.launch_status = "closing"
		write_herdr_buffer_vars(session)
		herdr.close_pane(session, {
			on_error = function(_, message)
				local current = state.opencode_sessions[session.bufnr]
				if current then
					current.launch_status = current.job_id and "attached" or "detached"
					write_herdr_buffer_vars(current)
				end
				util.notify("Failed to close Agent Herdr tab: " .. tostring(message), vim.log.levels.ERROR)
				refresh_chat_panel()
			end,
			on_success = function()
				local current = state.opencode_sessions[session.bufnr]
				if not current then
					return
				end
				local label = M.display_title(current)
				if current.job_id then
					state.opencode_deleted_jobs[current.job_id] = true
					pcall(vim.fn.jobstop, current.job_id)
				end
				herdr.remove_route(current)
				remove_session(current.bufnr, { delete_buffer = true })
				if was_active then
					sync_active_state(newest_live_session())
				end
				util.notify("Deleted Agent chat: " .. label)
				refresh_chat_panel()
			end,
		})
		return true
	end

	if session.job_id and session_is_running(session) then
		state.opencode_deleted_jobs[session.job_id] = true
		pcall(vim.fn.jobstop, session.job_id)
	end
	remove_session(session.bufnr, { delete_buffer = true })

	if was_active then
		local replacement = newest_live_session()
		sync_active_state(replacement)
	end

	return true
end

function M.resync(bufnr)
	local session = session_for_buffer(bufnr or state.opencode_active_buf)
	if not session then
		util.notify("Agent chat buffer not found", vim.log.levels.WARN)
		return false
	end

	if not session.hook_started_with_env then
		util.notify("Agent chat #" .. session.id .. " needs restart for hook IPC", vim.log.levels.WARN)
		refresh_chat_panel()
		return false
	end

	if not server_is_listening(session.hook_server) then
		local server = ensure_hook_server(session.hook_server)
		if not server then
			util.notify("Failed to restart Agent hook IPC for chat #" .. session.id, vim.log.levels.WARN)
			refresh_chat_panel()
			return false
		end
		session.hook_server = server
		vim.b[session.bufnr].opencode_hook_server = server
	end
	if session.launch_mode == "herdr" then
		if session.pending_route or not session_is_running(session) then
			util.notify("Attach the chat before refreshing its route", vim.log.levels.WARN)
			return false
		end
		local routed, err = herdr.write_route(session)
		if not routed then
			util.notify(err or "Failed to update Agent Herdr hook routing", vim.log.levels.WARN)
			refresh_chat_panel()
			return false
		end
	end

	util.notify("Agent hook IPC " .. M.ipc_status_label(session) .. ": " .. M.display_title(session))
	refresh_chat_panel()
	return true
end

local function attach_existing_agent(agent, previous_session, external)
	M.remember_previous_buffer()
	vim.cmd("enew")
	local session = new_session(vim.api.nvim_get_current_buf(), agent.foreground_cwd or agent.cwd or vim.fn.getcwd())
	session.backend = agent.agent or "opencode"
	session.project = agents.project()
	local status_map = {
		blocked = "WAIT",
		done = "DONE",
		idle = "IDLE",
		unknown = "IDLE",
		working = "RUN",
	}
	session.task_status = status_map[agent.agent_status] or "IDLE"
	session.title = agent.title or agent.display_agent

	session.external_attachment = external == true
	local metadata = herdr.launch_metadata(agent)
	session.tandem_configured = metadata ~= nil
	session.tandem_root = metadata and metadata.tandem_root
	if external then
		session.launch_mode = "herdr"
		session.herdr_agent_name = agent.name or agent.pane_id
	else
		if not session_hook_env(session) then
			delete_session_buffer(session.bufnr)
			util.notify("Failed to start Agent hook IPC", vim.log.levels.ERROR)
			return nil
		end
		local prepared, err = herdr.prepare(session, agent.name)
		if not prepared then
			delete_session_buffer(session.bufnr)
			util.notify(err or "Failed to update Agent Herdr routing state", vim.log.levels.ERROR)
			return nil
		end
	end
	session.herdr_pane_id = agent.pane_id
	session.herdr_tab_id = agent.tab_id
	session.herdr_workspace_id = agent.workspace_id
	session.launch_status = "detached"
	initialize_chat_buffer(session)
	write_herdr_buffer_vars(session)
	if previous_session then
		remove_session(previous_session.bufnr, { delete_buffer = true })
	end

	local attached, err = start_herdr_attachment(session)
	if not attached then
		session.launch_status = "detached"
		write_herdr_buffer_vars(session)
		util.notify(err or "Failed to attach to " .. tostring(agent.name), vim.log.levels.ERROR)
	elseif not external and not (metadata and metadata.tandem_route) then
		util.notify(
			"This agent predates Tandem reattachment. Resume it in a new process to follow this editor.",
			vim.log.levels.WARN
		)
	end
	return session
end

local attaching = {}

---Explicitly attach a live agent, including externally launched agents.
function M.attach_agent(target, callback, expected)
	ensure_session_state()
	local project = attachment.project()
	local selected_backend = agents.get(project)
	local selection_revision = agents.revision(project)
	if attaching[target] then
		return
	end
	attaching[target] = true
	herdr.get_agent(target, function(agent, err)
		attaching[target] = nil
		if
			attachment.project() ~= project
			or agents.get(project) ~= selected_backend
			or agents.revision(project) ~= selection_revision
		then
			if callback then
				callback(nil)
			end
			return
		end
		if expected and not attachment.matches(expected, agent) then
			util.notify("Remembered agent is unavailable or has changed", vim.log.levels.WARN)
			if callback then
				callback(nil)
			end
			return
		end
		if not agent or not agents.valid(agent.agent) then
			util.notify(err or "Only OpenCode and Pi agents support Neovim attachment", vim.log.levels.WARN)
			if callback then
				callback(nil)
			end
			return
		end
		local previous
		for _, session in pairs(state.opencode_sessions) do
			if session.herdr_agent_name == (agent.name or agent.pane_id) and session.herdr_pane_id == agent.pane_id then
				if session_is_running(session) then
					M.focus(session.bufnr)
					attachment.save(project, session)
					if callback then
						callback(session)
					end
					return
				end
				previous = session
			end
		end
		local managed = #herdr.filter_agents({ agent }) > 0
		local session = attach_existing_agent(agent, previous, not managed)
		if session and session_is_running(session) then
			attachment.save(project, session)
		end
		if callback then
			callback(session)
		end
	end)
end

function M.attach_existing()
	require("agents.agent_dashboard").open()
end

function M.launch_status_label(session)
	if not session or session.launch_mode ~= "herdr" then
		return "DIRECT"
	end
	return tostring(session.launch_status or "unknown"):upper()
end

function M.herdr_available()
	return herdr.available()
end

function M.herdr_workspace_id()
	return herdr.opencode_workspace_id()
end

local function reset_target_resolution(resolution)
	local pending = resolution.pastes
	local should_focus = resolution.focus
	resolution.focus = false
	resolution.in_flight = false
	resolution.pastes = {}
	return pending, should_focus
end

local function finish_target_resolution(resolution, session, message)
	local pending, should_focus = reset_target_resolution(resolution)
	if not session or not session_is_running(session) then
		if #pending > 0 then
			util.notify(message or "Agent chat was not ready; queued context was not sent", vim.log.levels.WARN)
		end
		return false
	end

	for _, text in ipairs(pending) do
		if session.paste_ready == false then
			queue_paste(session, text)
		else
			send_paste_payload(session, text)
		end
	end
	if should_focus and selected_target(session) and agents.revision(resolution.project) == resolution.revision then
		M.focus(session.bufnr)
	end
	return true
end

local function represented_herdr_sessions()
	local represented = {}
	local local_sessions = {}
	for _, session in pairs(state.opencode_sessions or {}) do
		if session.herdr_agent_name then
			local_sessions[session.herdr_agent_name] = session
			if session.launch_status ~= "detached" and session.launch_status ~= "exited" then
				represented[session.herdr_agent_name] = true
			end
		end
	end
	return represented, local_sessions
end

local function create_target_session(resolution)
	local session = M.create({
		backend = resolution.backend,
		cwd = resolution.cwd,
		project = resolution.project,
		native_session_id = agents.resume(resolution.project, resolution.backend),
		background = agents.project() ~= resolution.project or agents.get() ~= resolution.backend or agents.revision(
			resolution.project
		) ~= resolution.revision,
	})
	if not session then
		finish_target_resolution(resolution, nil, "Failed to create an agent chat; queued context was not sent")
		return
	end
	finish_target_resolution(resolution, session)
end

local function select_target_agent(resolution, candidates, callback)
	if #candidates == 1 then
		callback(candidates[1])
		return
	end

	vim.ui.select(candidates, {
		prompt = "Attach agent in this Herdr tab",
		format_item = function(agent)
			local cwd = vim.fn.fnamemodify(agent.foreground_cwd or agent.cwd or "", ":~")
			return string.format("%s  [%s]  %s", agent.name, agent.agent_status or "unknown", cwd)
		end,
	}, function(choice)
		if not choice then
			finish_target_resolution(
				resolution,
				nil,
				"Agent session selection was cancelled; queued context was not sent"
			)
			return
		end
		callback(choice)
	end)
end

local function attach_target_agent(agent, previous_session, external)
	if vim.g.opencode_chat_test and M._test.attach_existing_agent then
		return M._test.attach_existing_agent(agent, previous_session, external)
	end
	return attach_existing_agent(agent, previous_session, external)
end

local function begin_target_resolution(resolution)
	if resolution.in_flight then
		return
	end
	resolution.in_flight = true
	resolution.revision = agents.revision(resolution.project)

	local active = M.active_session()
	if active then
		finish_target_resolution(resolution, active)
		return
	end
	if not herdr.available() then
		create_target_session(resolution)
		return
	end

	local represented, local_sessions = represented_herdr_sessions()
	herdr.list_agents({
		on_error = function(_, message)
			finish_target_resolution(resolution, nil, "Failed to list Herdr agents: " .. tostring(message))
		end,
		on_success = function(live_agents)
			local function target_changed()
				return agents.project() ~= resolution.project
					or agents.get() ~= resolution.backend
					or agents.revision(resolution.project) ~= resolution.revision
			end
			if target_changed() then
				finish_target_resolution(resolution, nil, "Agent target changed; queued context was not sent")
				return
			end

			-- Explicit remembered identity takes priority over tab-local discovery.
			-- A successful listing distinguishes a stale record from a transport error.
			local remembered = attachment.load(resolution.project, resolution.backend)
			local candidates = {}
			for _, agent in ipairs(live_agents) do
				if remembered and attachment.matches(remembered, agent) then
					candidates = { agent }
					break
				end
			end
			if #candidates == 0 then
				candidates = herdr.filter_agents(
					live_agents,
					represented,
					{ tab_id = vim.env.HERDR_TAB_ID, backend = resolution.backend }
				)
			end
			if #candidates == 0 then
				create_target_session(resolution)
				return
			end
			select_target_agent(resolution, candidates, function(agent)
				if target_changed() then
					finish_target_resolution(resolution, nil, "Agent target changed; queued context was not sent")
					return
				end
				local managed = #herdr.filter_agents({ agent }) > 0
				local session = attach_target_agent(agent, local_sessions[agent.name], not managed)
				if not session or not session_is_running(session) then
					finish_target_resolution(resolution, nil, "Failed to attach agent; queued context was not sent")
					return
				end
				attachment.save(resolution.project, session)
				finish_target_resolution(resolution, session)
			end)
		end,
	})
end

---Compatibility wrapper for callers expecting a boolean start result.
---
---@return boolean true when Agent starts successfully, false when it fails.
function M.start()
	return M.create() ~= nil
end

---Creates a new Agent chat buffer and focuses it.
---
---@return boolean true when Agent starts successfully, false when it fails.
function M.new()
	return M.start()
end

---Ensures a running Agent chat buffer exists, starting it if needed.
---
---@return boolean true when a live Agent session is available.
function M.ensure()
	if M.active_session() then
		return true
	end

	return M.start()
end

---Sends text to an agent terminal session.
---
---@param text string text to paste into Agent
---@param opts? {bufnr?: integer} target options
---@return boolean true when payload was sent.
function M.paste(text, opts)
	opts = opts or {}

	local session
	if opts.bufnr then
		session = session_for_buffer(opts.bufnr)
		if not session_is_running(session) then
			util.notify("Agent target buffer is not live", vim.log.levels.WARN)
			return false
		end
	else
		session = M.active_session()
		if not session then
			local resolution = resolution_for_target()
			table.insert(resolution.pastes, text)
			begin_target_resolution(resolution)
			return true
		end
	end

	if not session_is_running(session) then
		return false
	end

	if session.paste_ready == false then
		queue_paste(session, text)
		return true
	end

	return send_paste_payload(session, text)
end

---Focuses a live Agent chat buffer and makes it the active send target.
---
---@param bufnr integer
---@return boolean
function M.focus(bufnr)
	M.cleanup()

	local session = session_for_buffer(bufnr)
	if not session or not util.is_valid_buffer(session.bufnr) then
		util.notify("Agent chat buffer not found", vim.log.levels.WARN)
		return false
	end

	M.remember_previous_buffer()
	if session_is_running(session) then
		M.activate_buffer(bufnr)
	end
	vim.api.nvim_set_current_buf(bufnr)
	if session_is_running(session) then
		vim.cmd("startinsert")
	end
	return true
end

---Toggles focus between the current buffer and the active Agent chat buffer.
function M.toggle()
	if util.is_opencode_buffer(vim.api.nvim_get_current_buf()) then
		M.switch_to_previous_buffer()
		return
	end

	M.remember_previous_buffer()
	local session = M.active_session()
	if session then
		vim.api.nvim_set_current_buf(session.bufnr)
		vim.cmd("startinsert")
		return
	end

	local project = attachment.project()
	local remembered = attachment.load(project, agents.get())
	if remembered then
		M.attach_agent(remembered.name, function(restored)
			if restored and session_is_running(restored) then
				return
			end
			if attachment.project() ~= project then
				return
			end
			vim.ui.select({ "Reattach an agent", "Cancel" }, {
				prompt = "Remembered Agent attachment unavailable",
			}, function(choice)
				if choice == "Reattach an agent" and attachment.project() == project then
					M.attach_existing()
				end
			end)
		end, remembered)
		return
	end

	local resolution = resolution_for_target()
	resolution.focus = true
	begin_target_resolution(resolution)
end

return M
