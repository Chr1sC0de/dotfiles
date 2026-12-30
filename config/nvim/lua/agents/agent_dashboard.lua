local chat = require("agents.chat")
local herdr = require("agents.herdr")
local navigation = require("workmux.herdr")
local util = require("agents.util")

local M = {}
local picker, timer
local conversation = require("agents.conversation")
local items, visible = {}, {}
local all, scope
local generation, loading, failure = 0, false, nil

local function identity(item)
	return item.name or item.agent_pane_id
end

local function local_session(item, sessions)
	for _, session in ipairs(sessions or chat.list()) do
		if session.herdr_agent_name == identity(item) and session.herdr_pane_id == item.agent_pane_id then
			return session
		end
	end
end

local function selected()
	return picker and not picker.closed and picker:current() or nil
end

local function connection_label()
	local ok, tandem = pcall(require, "agents.tandem")
	if not ok or type(tandem.status) ~= "function" then
		return "Editor Tandem: unavailable"
	end
	local status = tandem.status()
	return "Editor Tandem: "
		.. (status.connected and "connected" or "disconnected")
		.. "  Project: "
		.. (status.root or "unknown")
end

local function item_status(session, record)
	local attached = session ~= nil and chat.is_running(session.bufnr)
	local configured = record ~= nil or (session and session.tandem_configured == true)
	local hooks = session and chat.ipc_status_label(session) or "—"
	if session and session.external_attachment then
		hooks = "Unavailable"
	end
	return attached and "Yes" or "No", configured and "Configured" or "Unknown", hooks
end

local function current()
	local item = selected()
	if item then
		local session = local_session(item) or conversation.from_item(item, herdr.launch_metadata(item.raw_agent or {}))
		local details = string.format(
			"Here: %s · Attached: %s\nTandem: %s · Hooks: %s",
			item.here and "Yes" or "No",
			item.attached,
			item.tandem,
			item.hooks
		)
		return session, details
	end
end
local summary = conversation.popup(current)

local function render()
	if not picker or picker.closed then
		return
	end
	local old = selected()
	visible = {}
	local sessions = chat.list()
	for _, item in ipairs(items) do
		item.here = scope(item)
		if all or item.here then
			local session = local_session(item, sessions)
			local record = herdr.launch_metadata(item.raw_agent or {})
			local s = session or conversation.from_item(item, record)
			local data = conversation.get(s)
			item.label = data.name or (s.title ~= item.agent and s.title) or identity(item)
			item.attached, item.tandem, item.hooks = item_status(session, record)
			item.text = table.concat({
				item.label,
				identity(item),
				item.agent or "",
				item.status or "",
				item.workspace_label or "",
				item.agent_cwd or "",
				item.attached == "Yes" and "attached" or "available",
				item.tandem,
				item.hooks,
			}, " ")
			table.insert(visible, item)
		end
	end
	table.sort(visible, function(a, b)
		if a.here ~= b.here then
			return a.here
		end
		return identity(a) < identity(b)
	end)
	local title = all and "All agents" or "Workspace"
	if #visible == 0 and not all then
		title = "No local agents"
	end
	picker.title = title
		.. " ("
		.. #visible
		.. ") · ^A "
		.. (all and "Workspace" or "All agents")
		.. " · K Summary · R Rename · ? Help"
		.. (failure and (" · STALE: " .. failure) or "")
		.. " · "
		.. connection_label()
	local p = picker
	p:find({
		on_done = function()
			if p.closed or picker ~= p then
				return
			end
			if old then
				for item, i in p:iter() do
					if item.agent_pane_id == old.agent_pane_id then
						p.list:move(i, true, true)
						break
					end
				end
			end
			summary.refresh()
		end,
	})
end

local function toggle_scope()
	all = not all
	render()
end

local function column(value, width)
	local text = vim.fn.strcharpart(value, 0, width)
	return text .. string.rep(" ", math.max(1, width + 2 - vim.fn.strdisplaywidth(text)))
end

local function format(item)
	local colors =
		{ working = "DiagnosticInfo", blocked = "DiagnosticWarn", done = "DiagnosticOk", error = "DiagnosticError" }
	return {
		{ item.attached == "Yes" and "● " or "○ ", "DiagnosticOk" },
		{ column(item.label, math.min(42, math.max(16, math.floor(vim.o.columns * 0.8) - 37))), "Title" },
		{ column(item.agent or "", 9), "Type" },
		{ column(item.status or "unknown", 9), colors[item.status] or "Comment" },
		{
			all and (item.here and "Here" or item.workspace_label)
				or (item.attached == "Yes" and "Attached" or "Available"),
			"Directory",
		},
	}
end

function M.refresh()
	if loading or not picker or picker.closed then
		return
	end
	if not herdr.available() then
		failure = "Herdr is unavailable in this Neovim session"
		render()
		return
	end
	loading = true
	local request = generation
	navigation.agent_snapshot(function(updated, err)
		if request ~= generation or not picker or picker.closed then
			return
		end
		loading = false
		failure = err
		if updated then
			items = updated
		end
		render()
	end)
end

local function stop_refresh()
	summary.close()
	generation = generation + 1
	loading = false
	if timer then
		timer:stop()
		timer:close()
		timer = nil
	end
end

function M.close()
	stop_refresh()
	if picker then
		picker:close()
	end
	picker = nil
end

local function open_selected()
	local item = selected()
	if not item then
		return
	end
	M.close()
	if item.agent == "opencode" or item.agent == "pi" then
		chat.attach_agent(identity(item))
	else
		navigation.focus_agent_item(item)
	end
end

local function detach_selected()
	local item = selected()
	local session = item and local_session(item)
	if not session then
		util.notify("This agent is not attached here")
		return
	end
	chat.detach(session.bufnr)
	render()
	M.refresh()
end

local function navigate_selected()
	local item = selected()
	if not item then
		return
	end
	M.close()
	navigation.focus_agent_item(item)
end

local function terminate()
	local item = selected()
	if not item then
		return
	end
	local record = herdr.launch_metadata(item.raw_agent or {})
	if not record or not record.managed_tab or record.managed_tab ~= item.tab_id then
		return util.notify("Only dedicated managed agent tabs can be terminated here", vim.log.levels.WARN)
	end
	vim.ui.input({ prompt = "Type delete to terminate " .. item.label .. ": " }, function(value)
		if value ~= "delete" then
			return
		end
		herdr.get_agent(identity(item), function(agent)
			local latest = agent and herdr.launch_metadata(agent)
			if
				not latest
				or latest.managed_tab ~= record.managed_tab
				or agent.name ~= identity(item)
				or agent.pane_id ~= item.agent_pane_id
				or agent.tab_id ~= record.managed_tab
			then
				return util.notify("Agent changed; termination cancelled", vim.log.levels.WARN)
			end
			local session = local_session(item)
			if session then
				chat.delete_buffer(session.bufnr)
				return
			end
			-- Closing only the owned pane also removes its tab when it is still the only pane.
			local target = { herdr_pane_id = agent.pane_id, herdr_route_path = herdr.route_path(agent.name) }
			herdr.close_pane(target, {
				on_success = function()
					herdr.remove_route(target)
					M.refresh()
				end,
				on_error = function(_, err)
					util.notify(err, vim.log.levels.ERROR)
				end,
			})
		end)
	end)
end

function M.open()
	if picker and not picker.closed then
		picker:focus()
		M.refresh()
		return
	end
	failure = nil
	items, visible, all = {}, {}, false
	scope = require("agents.workspace").scope(require("agents.attachment").project())
	local keys = {
		["<C-a>"] = { "toggle_scope", mode = { "n", "i" }, desc = "Workspace / all agents" },
		K = { "summary", mode = "n", desc = "Conversation summary" },
		gK = { "regenerate", mode = "n", desc = "Regenerate summary" },
		R = { "rename_agent", mode = "n", desc = "Rename agent" },
		D = { "terminate_agent", mode = "n", desc = "Terminate managed agent" },
		p = { "toggle_preview", mode = "n", desc = "Terminal preview" },
		d = { "detach_agent", mode = "n", desc = "Detach agent" },
		o = { "navigate_agent", mode = "n", desc = "Go to agent" },
		r = { "refresh_agents", mode = "n", desc = "Refresh agents" },
		q = { "close", mode = "n" },
	}
	local Snacks = _G.Snacks or require("snacks")
	picker = Snacks.picker.pick({
		title = "Agent Attachments",
		show_empty = true,
		finder = function()
			return visible
		end,
		format = format,
		layout = { preset = "default", hidden = { "preview" } },
		on_change = function(_, item)
			if item then
				summary.refresh()
			end
		end,
		preview = navigation.preview_agent,
		confirm = open_selected,
		actions = {
			toggle_scope = toggle_scope,
			summary = function()
				summary.toggle(false)
			end,
			regenerate = function()
				summary.toggle(true)
			end,
			rename_agent = function()
				local s = current()
				if s then
					conversation.prompt(s, render)
				end
			end,
			terminate_agent = terminate,
			detach_agent = detach_selected,
			navigate_agent = navigate_selected,
			refresh_agents = M.refresh,
		},
		win = { input = { keys = keys }, list = { keys = keys } },
		on_close = stop_refresh,
	})
	render()
	M.refresh()
	timer = vim.uv.new_timer()
	timer:start(2000, 2000, vim.schedule_wrap(M.refresh))
end

M._test = {
	item_status = function(item)
		return item_status(local_session(item), herdr.launch_metadata(item.raw_agent or {}))
	end,
	render = render,
	selected = selected,
	detach = detach_selected,
}
return M
