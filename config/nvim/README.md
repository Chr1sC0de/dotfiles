# README

## Worktree Keybindings

This config adds a multiplexer-aware worktree workflow under `<leader>w`. The
leader key is space. Inside Herdr, commands use Herdr-native workspaces,
worktrees, panes, and agents. Inside tmux, the same commands retain their
existing [Workmux](https://workmux.raine.dev/) behavior. Herdr takes precedence
if both `HERDR_ENV` and `TMUX` are present.

| Key | Action |
| --- | --- |
| `<leader>wa` | Prompt for a contextual task. Herdr generates a branch, starts a single-pane OpenCode workspace in the background, submits the task, and notifies when it has started; Workmux runs `add -A -p`. Visual mode includes the selection. |
| `<leader>wA` | Prompt for an explicit branch, create its worktree, and open Neovim in the root pane without starting OpenCode. |
| `<leader>wo` | Pick and open a worktree; Herdr also offers local/remote branches and opens Neovim when a workspace is required. |
| `<leader>wO` | Pick and open a worktree, using `opencode --continue` when Herdr must recreate its workspace. |
| `<leader>ww` | Browse worktrees and open Neovim in Herdr; open the Workmux worktree dashboard in tmux. |
| `<leader>wd` | Browse live Herdr agents with pane previews, or open the Workmux dashboard in tmux. |
| `<leader>wD` | Open Workmux dashboard diff; Herdr reports that no native equivalent exists. |
| `<leader>ws` | Toggle the Workmux sidebar; in Herdr use its native `prefix+b` sidebar. |
| `<leader>wn` | Focus the next agent, wrapping at the end. |
| `<leader>wp` | Focus the previous agent, wrapping at the beginning. |
| `<leader>wL` | Focus the latest done/blocked Herdr agent or Workmux's last done agent. |
| `<leader>wc` | Close an open non-main workspace while preserving its worktree. |
| `<leader>wm` | Merge through Workmux; Herdr reports that merging remains an explicit Git operation. |
| `<leader>wr` | Exactly confirm and remove a selected non-main worktree. |

In Herdr, `wo`, `wO`, and `ww` show existing worktrees followed by
`[local]` branches without checkouts and `[remote]` branches. The picker uses
cached Git refs immediately. Select **Fetch remotes / refresh** to fetch all
remotes and reload the list; available refs remain usable if fetching fails.

When a workspace must be created or reopened, `wo` and `ww` start `nvim .`
in the checkout. Use `wO` to resume OpenCode instead, or `wa` to submit an OpenCode
task. Existing workspaces are simply focused without starting another process.

New Herdr checkouts created from Neovim use `~/.herdr/worktrees/<origin-repo>/<branch-slug>`
when Git has a usable `origin` URL, even if the local checkout folder has a
different name. Without `origin`, Herdr chooses the path. If you set a custom
`[worktrees].directory` in Herdr, set `vim.g.workmux_herdr_worktree_dir` to the
same absolute or `~/`-relative directory for Neovim-created checkouts.

Remote rows show matching local branches and whether their checkout is open.
Selecting one reuses a local branch whose upstream is that exact remote ref,
including differently named branches. A unique match opens directly; multiple
matches offer a local-branch chooser. This applies equally to `main`, `master`,
and feature branches. A same-name local branch at the identical commit with no
upstream gains the selected upstream and is reused.

Opening an existing local branch reports whether it is equal, ahead, behind, or
diverged from the selected remote, with commit counts. Local commits and working
files remain unchanged, including in dirty or behind checkouts. Existing
upstreams are preserved. If a same-name branch has a different upstream, or has
different commits and no upstream, choose to open it unchanged or supply another
local name.

When no matching local branch exists, selecting `[remote] origin/feature/foo`
creates local `feature/foo` at that remote commit and explicitly sets its
upstream to `origin/feature/foo`. If checkout creation fails after the tracking
branch was created, retry using its `[local]` row. Opening an existing workspace
focuses it without starting another process. Tmux/Workmux retains its existing
picker behavior.

Use `:WorktreePromptContextToggle` to switch `<leader>wa` and
`:WorktreeAddPrompt` between context-aware prompts and plain prompt text for the
current Neovim session. Context-aware mode is enabled by default. The old
`:WorkmuxPromptContextToggle` and `:WorkmuxAddPrompt` names remain aliases.

The implementation lives in `lua/workmux/`, is exposed through
`lua/config/workmux.lua`, and registers its own keymaps from
`lua/workmux/commands.lua`. Workmux TUI commands use `FTerm` when available and
fall back to a Neovim terminal tab. Herdr orchestration uses its structured CLI
responses directly and leaves the Sessionizer plugin independent.

## Agent Integration

Use `:AgentBackend` / `<leader>aB` to select OpenCode or Pi per checkout.
Switching keeps their conversations and terminal drafts independent. All
`:OpenCode…` commands remain compatibility aliases for `:Agent…`; existing
mappings are unchanged. Shared modules now live in `lua/agents/`, with backend
adapters in `backends/` and project selection in `selection.lua`.

This config includes a backend-neutral OpenCode/Pi chat bridge under `lua/agents/` and a hook
receiver at `bin/opencode-nvim-hook`.

Run `:AgentCommit` to stage all saved changes, generate a Conventional Commit
message, and commit automatically in the background with normal Git hooks.
You can keep editing: unsaved buffers are left alone, and edits saved after
staging remain unstaged for your next commit. Progress and completion appear
as notifications without opening a popup or taking focus.

For the manual workflow, run `:AgentPrepareCommit` to stage changes and prepare
a message without committing. If a prepared message exists, `:AgentCommit`
uses that message and staged snapshot without restaging or regenerating.
Changing the staged snapshot aborts the operation and discards the prepared
message; it never automatically restages within that invocation. If a commit
fails and its staged snapshot still matches, the message is retained so
`:AgentCommit` can retry. Otherwise, prepare again or run `:AgentCommit` afresh.

Run `:AgentReviewCommit` before committing to open an optional review popup.
Press `a` or `<Enter>` to accept and commit, `e` to edit the subject, `f` to
send feedback to the originating backend and request another proposal, or `r` to reject the
prepared message while preserving staged changes. Press `q` or `<Esc>` to close
the popup without discarding the prepared message. `:AgentCommit` remains
available when no review is needed.

Inside Herdr, `<leader>an` starts the selected backend in a new background tab
in the current workspace, without changing the editor's splits, focus or zoom.
Lifecycle notifications report startup, readiness, and failure. The Neovim
chat buffer displays the terminal through `herdr agent attach` and includes a
virtual keybinding header, so the attached buffer remains the primary chat UI
while Herdr retains native agent detection. Outside Herdr, chats continue to
launch directly in Neovim terminals.

Queries (analysis-only instructions) and edits (live buffer changes) run as
independent background processes: OpenCode uses `opencode run --standalone --format json`,
while Pi uses JSON print mode. They can run in parallel without creating Herdr
panes. Open completed results with `:AgentJobs`; `f` continues the original
backend's native conversation in the background, `s` returns to the source, and
`q` closes the result tab. Press `c` in a completed result to continue its actual
conversation in the regular Agent terminal, with normal interactive permissions.
This focuses an existing terminal, reattaches its existing Herdr agent inside
Neovim, or resumes the job's session directly in the current Neovim window.
It never creates a new split, tab, or Herdr backing pane; an existing Herdr pane
stays intact when attached. Resume uses the job's original working directory,
selects its backend, and makes it the `<leader>aa` target, with the result buffer
as the return destination. Other chats remain available through `<leader>ab`.
Repeated presses reuse the same terminal. Directly resumed agents follow the
Neovim terminal lifecycle, without Herdr's detached-process persistence.
Ordinary new Agent chats retain automatic Herdr launch behavior.
Background follow-ups and interactive continuation cannot write to the same
conversation concurrently, including while its Herdr agent is detached.
Jobs/results are session-only; native conversation IDs support resume.
Switching backends never redirects a running job or its follow-ups.

Use `:AgentQuery` to ask without editor context, `:AgentQueryFile` for the
current file, and `:AgentQuerySelection` for selected text. Diagnostic queries
use `:AgentQueryFileDiagnostics`, `:AgentQueryLineDiagnostics`, or
`:AgentQuerySelectionDiagnostics`. Queries are instructed not to modify files or buffers;
this is instruction-only, with normal filesystem and network access through the backend's native tools.
`:AgentEditFile` and `:AgentEditSelection` apply requested file changes.
The former `:OpenCodeCommand*` names have been replaced; existing keybindings
still work (`<leader>aq`, `<leader>ac`, `<leader>ar`, and `<leader>ae`).

Managed launches pass Tandem's workspace/editor environment to the selected backend
process and load guidance from `opencode-instructions/`. Coding and analysis
sessions allow tool permissions without approval prompts; text-generation jobs
remain tool-free. The local `opencode-plugin/` only forwards Neovim status
notifications for OpenCode; `pi-extension/` supplies Pi lifecycle events.
Both use their native shell tool for Tandem editing.

`<leader>aA` lists agents in the same Herdr workspace **or** Git worktree.
`Ctrl-a` switches between local and all agents in insert or normal mode. A filled
circle marks an attachment to this editor; `Here` in the global view means local,
not necessarily attached. Enter opens the selection. In normal mode, `p` toggles
the terminal preview, `o` navigates to Herdr, `d` detaches, `D` terminates a
dedicated managed agent after confirmation, and `r` refreshes.

In this picker and `<leader>ab`, use `R` to rename, `K` to toggle a conversation
summary and `gK` to force a refresh. Moving the cursor reads only cached summaries.
The session panel uses `gr` for hook resync and `D` for confirmed deletion.
Renaming a managed agent updates its dedicated tab, not its routing ID.

After the first completed exchange, Pi/OpenCode can make one additional text-only
model request for a name and summary. `K` refreshes missing or stale summaries.
The prompt includes recent Pi message text when available, otherwise terminal
scrollback. Names and summaries are stored in `stdpath("state")/opencode/conversations/`.
Set `vim.g.agent_auto_summary = false` to disable automatic requests. Set
`vim.g.agent_summary_models = { pi = "provider/model", opencode = "provider/model" }`
to choose lightweight models; omitted entries use the backend default.

Attaching an agent with `<leader>aA` remembers its identity per backend for the current project
(each Git worktree is separate). `<leader>aa` returns to that attachment, including
after restarting Neovim, retaining the existing agent conversation and its model.
If the remembered agent is missing or has moved to a different pane/workspace,
the toggle offers reattachment rather than silently creating or selecting another chat.

Choose separate query, edit, and commit-message models with `<leader>am` or
`:AgentEphemeralModel [query|edit|commit]`. Commit generation and message revisions use the saved commit model.
The picker uses the selected backend's catalog: OpenCode V2's authenticated
model API (including `provider/model#variant`) or Pi's `--list-models`. Discovery times out after ten seconds.
On failure, the picker uses its last successful catalog, labeled **cached**.
Only model IDs and labels are cached, never provider credentials.
**CLI default**, **Custom…**, and the current selection remain available even
when discovery fails. An unlisted saved model is retained until you change it.

Selections are saved immediately in
`stdpath("state")/opencode/ephemeral-models.json` (OpenCode) and
`stdpath("state")/opencode/pi-ephemeral-models.json` (Pi) and restored across Neovim
restarts for all projects on this machine. Before selecting a model, jobs follow
their backend's CLI default; selecting **CLI default** restores that behavior.
A failed save leaves the selection active for the current session and displays
a warning. Existing thread follow-ups retain their original job's model;
starting a fresh edit from a result uses the saved edit preference.

Use `:AgentChatAttach` or `<leader>aA` to reconnect to a surviving agent across
the current Herdr session. The chat-buffer panel also provides `a` for this
picker. Explicitly deleting a chat closes its backing Herdr pane; hiding its
buffer or exiting Neovim leaves the agent running. When the backing agent exits for
any reason, its dedicated Herdr pane closes automatically and an attached
Neovim chat buffer is removed. This cleanup is owned by the Herdr pane, so it
still runs while Neovim is detached or closed.

The model picker configures **background queries, edits, and commit generation**,
not a running interactive chat. Change interactive models using each CLI's native
model picker. Model IDs are backend-specific and are not translated between providers.
Existing state directories and hook/environment names retain their legacy names
for compatibility; saved attachments, native session IDs, and preferences need no migration.

The dotfiles installer symlinks `config/nvim` by default, so the Neovim-side
hook script is installed automatically on a new machine:

```text
$HOME/.config/nvim/bin/opencode-nvim-hook
```

Managed launches automatically load `opencode-plugin/` through their private
OpenCode configuration. The plugin forwards prompt, completion, failure, and
input-request events to Neovim. No global hook registration is needed.

Run `:OpenCodeHealth` to check the CLI, Tandem, bridge, and Herdr integration.
The chat panel shows IPC as `READY`, then `SEEN` after a lifecycle event.

See [Tandem integration](../../docs/tandem-integration.md) for setup, the editing
contract, and reproducible checks.

## Subtree

To work with the current folder as a subtree

```bash
# add the remote
git remote add nvim-config git@github.com:Chr1sC0de/nvim-config.git

# to pull any changes to the main branch
git subtree pull --prefix=config/nvim nvim-config main --squash

# to push any changes to the main branch
git subtree push --prefix=config/nvim nvim-config main
```

## On-demand Tree-sitter installation

The language list in `lua/plugins/treesitter.lua` is an allowlist, not a startup
installation list. Opening a real file or normal unsaved buffer installs its
missing parser and dependencies in a serialized background worker. Special
buffers do not trigger installation. Existing parsers are retained.

Markdown fences are scanned once on open (after the Markdown parser becomes
available). Allowed fenced languages are queued even if their parsers are not
installed yet. Editing a buffer or switching back to it does not rescan fences;
install a newly added fence language explicitly.

```vim
:DotfilesTSInstall          " Install/retry the current filetype's parser
:DotfilesTSInstall python   " Install/retry an allowed language
:DotfilesTSUpdate           " Reconcile installed supported parsers
:DotfilesTSUpdate python    " Explicitly reconcile a selected parser
:DotfilesTSRebuild python   " Force a selected parser rebuild
:DotfilesTSLog              " Open the latest worker log; :edit! refreshes it
```

Lazy builds reconcile installed supported languages only. File opens never
check for updates to installed parsers. Full audit provisioning remains explicit.
Success is silent; failures notify with a log/retry hint. A failed automatic batch
is not automatically retried during the same session. Use `DotfilesTSInstall`
to retry a missing parser, or `DotfilesTSUpdate` for a failed update/query refresh.

To disable automatic installs, set this before plugin setup (explicit commands
remain available):

```lua
vim.g.dotfiles_ts_auto_install = false
```
