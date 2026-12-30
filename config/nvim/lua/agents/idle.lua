local M = {}
local api = vim.api
local ns = api.nvim_create_namespace("agents-idle")
local art = require("agents.idle_art")
local groups = {}
api.nvim_create_autocmd("ColorScheme", {
	group = api.nvim_create_augroup("AgentIdlePalette", { clear = true }),
	callback = function()
		groups = {}
	end,
})

local function color(top, bottom)
	local key = top .. bottom
	if not groups[key] then
		local name = "AgentPixel" .. top:byte() .. "_" .. bottom:byte()
		api.nvim_set_hl(0, name, { fg = art.palette[top], bg = bottom ~= "_" and art.palette[bottom] or nil })
		groups[key] = name
	end
	return groups[key]
end

local function render(sprite)
	local lines = {}
	for y = 1, #sprite, 2 do
		local chunks = {}
		for x = 1, #sprite[y] do
			local upper, lower = sprite[y]:sub(x, x), sprite[y + 1]:sub(x, x)
			-- Paint only the occupied half when the other pixel is transparent.
			local glyph, group = " ", "Normal"
			if upper ~= "_" then
				glyph, group = "▀", color(upper, lower)
			elseif lower ~= "_" then
				glyph, group = "▄", color(lower, "_")
			end
			local last = chunks[#chunks]
			if last and last[2] == group then
				last[1] = last[1] .. glyph
			else
				table.insert(chunks, { glyph, group })
			end
		end
		table.insert(lines, chunks)
	end
	return lines
end

local function draw(session, win, tick)
	local width, height = api.nvim_win_get_width(win), api.nvim_win_get_height(win)
	local lines, cols = {}, math.min(width, 32)
	for _, frames in ipairs(art.sizes) do
		local sprite = frames[tick % #frames + 1]
		if #sprite[1] <= width and #sprite / 2 + 5 <= height then
			cols = #sprite[1]
			lines = render(sprite)
			break
		end
	end
	local name = session.backend == "pi" and "Pi" or "OpenCode"
	local label = (session.launch_status == "starting" and "Waking up " or "Connecting to ") .. name
	if #label + 3 > cols then
		label = name:sub(1, math.max(0, cols - 3))
	end
	local dots = math.min(cols, math.floor(tick % 9 / 3) + 1)
	local pad = math.max(0, math.floor((cols - #label - 3) / 2))
	local text = string.rep(" ", pad) .. label .. string.rep(".", dots)
	table.insert(lines, { { text .. string.rep(" ", cols - #text), color("w", "_") } })
	if cols >= 16 and height >= 5 then
		-- Indeterminate: no percentage is available during attachment.
		local track = math.floor(cols * 0.7)
		local pos = math.abs(tick % (2 * track) - track)
		local margin = math.floor((cols - track - 1) / 2)
		table.insert(lines, {
			{ string.rep(" ", margin) .. string.rep("━", pos), color("f", "_") },
			{ "★", color("y", "_") },
			{ string.rep("━", track - pos) .. string.rep(" ", cols - margin - track - 1), color("v", "_") },
		})
	end
	local centered = {}
	for _ = 1, math.floor((height - #lines - 3) / 2) do
		table.insert(centered, { { " " } })
	end
	for _, line in ipairs(lines) do
		local indent = string.rep(" ", math.floor((width - cols) / 2))
		table.insert(line, 1, { indent })
		table.insert(centered, line)
	end
	api.nvim_buf_set_extmark(session.bufnr, ns, 0, 0, { id = 1, virt_lines = centered })
end

function M.stop(session)
	if not session.idle_frame then
		return
	end
	session.idle_frame = nil
	if api.nvim_buf_is_valid(session.bufnr) then
		api.nvim_buf_clear_namespace(session.bufnr, ns, 0, -1)
	end
end

function M.start(session)
	local buf, tick = session.bufnr, 0
	local function frame()
		if session.idle_frame ~= frame then
			return
		end
		if session.exited or session.launch_status == "detached" or not api.nvim_buf_is_loaded(buf) then
			return M.stop(session)
		end
		-- Terminal initialization can emit blank rows before the first real screen.
		if session.job_id then
			for _, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
				if line:find("%S") then
					return M.stop(session)
				end
			end
		end
		local win = vim.fn.bufwinid(buf)
		if win ~= -1 then
			draw(session, win, tick)
		end
		tick = tick + 1
		vim.defer_fn(frame, art.frame_ms)
	end
	session.idle_frame = frame
	vim.defer_fn(frame, 150)
end

return M
