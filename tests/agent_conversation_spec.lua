vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/config/nvim")
local tmp = vim.fn.tempname()
vim.env.XDG_STATE_HOME = tmp
vim.env.HERDR_WORKSPACE_ID = "w1"
vim.env.HERDR_TAB_ID = "w1:t1"
vim.fn.mkdir(tmp .. "/checkout/.git", "p")
vim.fn.mkdir(tmp .. "/checkout/sub", "p")
vim.fn.mkdir(tmp .. "/linked", "p")
vim.fn.writefile({ "gitdir: ../checkout/.git/worktrees/linked" }, tmp .. "/linked/.git")
assert(vim.uv.fs_symlink(tmp .. "/checkout", tmp .. "/alias"))
local here = require("agents.workspace").scope(tmp .. "/checkout")
assert(here({ workspace_id = "w1", tab_id = "w1:t2" }))
assert(here({ workspace_id = "w2", cwd = tmp .. "/alias/sub" }))
assert(not here({ workspace_id = "w2", cwd = tmp .. "/linked" }))
assert(not here({}))
local herdr = require("agents.herdr")
local conversation = require("agents.conversation")
local calls, renames, reply = 0, 0, nil
herdr._test.run = function(args)
	assert(args[1] == "tab" and args[2] == "rename" and args[3] == "w1:t2")
	renames = renames + 1
end
vim.g.agent_summary_models = { pi = "fixture" }
require("agents.backend").generate = function(prompt, cwd, cb, model, id)
	assert(model == "fixture" and id == "pi")
	assert(prompt:find("identify local agents") and not prompt:find("hidden tool output"))
	calls = calls + 1
	reply = function()
		cb(
			0,
			vim.json.encode({
				name = "Identify local agents",
				goal = "Match workspace",
				progress = "Scoped",
				next = "Test",
			})
		)
	end
	return 1
end
local s = {
	herdr_pane_id = "w1:p1",
	herdr_agent_name = "agent",
	backend = "pi",
	herdr_tab_id = "w1:t2",
	managed_tab = "w1:t2",
}
local detached = vim.deepcopy(s)
s.native_session_id = "native"
s.native_session_path = tmp .. "/session.jsonl"
vim.fn.writefile({
	vim.json.encode({ message = { role = "user", content = { { type = "text", text = "identify local agents" } } } }),
	vim.json.encode({ message = { role = "toolResult", content = { { type = "text", text = "hidden tool output" } } } }),
}, s.native_session_path)
conversation.bind(s)
conversation.completed(s)
assert(calls == 1)
assert(not conversation.generate(s, true))
reply()
assert(renames == 1 and conversation.get(detached).name == "Identify local agents")
conversation.completed(s)
assert(conversation.get(s).stale and calls == 1)
local focus = vim.api.nvim_get_current_win()
local selected = s
local popup = conversation.popup(function()
	return selected
end)
popup.toggle(false)
assert(calls == 2 and vim.api.nvim_get_current_win() == focus)
selected = { backend = "pi", herdr_pane_id = "other" }
popup.refresh()
assert(calls == 2, "navigation must not generate")
conversation.rename(detached, "My own title")
reply()
assert(conversation.get(s).name == "My own title" and not conversation.get(s).stale)
popup.close()
assert(#vim.api.nvim_list_wins() == 1)
assert(not conversation.generate(s, false))
assert(conversation.generate(s, true))
reply()
assert(conversation.get(s).name == "My own title")
local old = renames
detached.managed_tab = nil
conversation.rename(detached, "Legacy agent")
assert(renames == old, "never rename a shared tab")
package.loaded["agents.conversation"] = nil
assert(require("agents.conversation").get(detached).name == "Legacy agent")
vim.fn.delete(tmp, "rf")
print("agent_conversation_spec.lua: ok")
