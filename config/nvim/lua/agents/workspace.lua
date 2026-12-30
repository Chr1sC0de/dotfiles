local M = {}

-- Scope the cache to one picker/discovery request. A linked checkout has its
-- own .git file; never compare common Git directories or repository names.
function M.scope(project)
	local workspace, tab = vim.env.HERDR_WORKSPACE_ID, vim.env.HERDR_TAB_ID
	local roots = {}
	local function root(path)
		if not path or path == "" then
			return nil
		end
		if roots[path] == nil then
			local real = vim.uv.fs_realpath(path)
			roots[path] = real and (vim.fs.root(real, ".git") or real) or false
		end
		return roots[path]
	end
	local here = root(project)
	return function(agent)
		if workspace and workspace ~= "" and workspace == agent.workspace_id then
			return true
		end
		if tab and tab ~= "" and tab == agent.tab_id and (not workspace or not agent.workspace_id) then
			return true
		end
		return not not (here and here == root(agent.agent_cwd or agent.foreground_cwd or agent.cwd))
	end
end
return M
