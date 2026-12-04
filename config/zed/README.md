# Zed: Neovim keybindings

This is opt-in and does not change Neovim or the dotfiles installer. Install Zed separately. From the repository root on Linux, link the config files you want:

```bash
zed_config="${XDG_CONFIG_HOME:-$HOME/.config}/zed"
mkdir -p "$zed_config"
ln -sT "$PWD/config/zed/keymap.json" "$zed_config/keymap.json"
ln -sT "$PWD/config/zed/settings.json" "$zed_config/settings.json"
```

These commands won't overwrite existing files. If you already have a keymap, append the blocks from `keymap.json` to your own keymap array. If you only want the bindings, skip linking `settings.json` and set `"vim_mode": true` in your own settings. The supplied settings carry over relative line numbers, a 10-line scroll margin, no wrapping, four-space indentation, and explicit system-clipboard yanks (`Space y` or `Ctrl-c`). They also enable the Which Key popup so you can pause after a prefix like `Space f` to see the available chords.

## Keybindings

`Space` is the leader, primarily in Normal and Visual mode. Uppercase letters below mean Shift. Native Zed Vim motions and text objects are still available. The full list is in [`keymap.json`](keymap.json); `Space f k` opens Zed's keymap editor.

| Keys | Zed behavior |
| --- | --- |
| `Space ff`, `fg` / `fs`, `f,` | File finder, project search, in-buffer search. Project search can seed from the word or selection. |
| `Space f.`, `ft`, `fz` | Current-pane tab switcher, tab switcher across panes, recent projects (not zoxide). |
| `-`, `Space -` / `E` | Reveal the current file in the project tree, or toggle focus between the tree and editor. Not an editable Oil buffer. |
| `Alt-h/j/k/l`, `Alt-t` / `Alt-Shift-t` | Move between splits, cycle Zed tabs within the pane. `Alt-t` in the terminal returns focus to the editor area. |
| `Space la`, `ld`, `lw`, `lr`, `gv` | Code actions, document outline, project symbols, references, definition in a split. Zed's native references motion is `grr`. |
| `Space cc`, `f'`, `f"`, `ek` / `ej` | Project diagnostics, file diagnostics, project diagnostics again, next/previous diagnostic. This isn't a general-purpose quickfix list. |
| `Space cp`, `cP`, `cf` | Copy project-relative path, absolute path, or filename. The first two also work on a selected project tree entry. |
| `Space n` / `N`, `s` / `S` | Add next/previous match or replace the newest selection with the next/previous match. `Space s` is also a prefix for longer chords. |
| `J` / `K` in Visual mode, `Space p` | Move selected lines or paste over the selection without replacing the yank. |
| `Space gg` / `gs`, `gk` / `gK`, `]h` / `[h` | Git panel, file history / repository graph, next/previous hunk. `Space ghs` toggles staging for a hunk rather than always staging it. |
| `Space jt`, `f/`, `oo`, `or` | Focus the terminal panel or pick a task. The terminal panel stands in for the old terminal picker and Overseer task list. |
| `Space tn` | Run the nearest available Zed task; requires the language/project to provide a matching task. |
| `F5`, `Shift-F5`, `F9`, `F10`–`F12` | Start/continue, stop, toggle breakpoint, step over/into/out. Set up debug targets in Zed separately. |
| `Space sl` / `sc` | Run code with Zed's Jupyter REPL when a supported kernel is available. Not Iron's terminal REPL or arbitrary motion-based send. |
| `Space ww` / `wA`, `aa` / `an`, Visual `as` | Zed's worktree picker/create, native agent focus/new thread, add selection to a thread. They don't use the Neovim Pi/OpenCode, Herdr, or Tandem integrations. |

Plugin-only features such as UndoTree, Dadbod, Obsidian, Neotest's summary, and the CMake-specific workflow are not ported. The keymap uses current Zed action names; if a binding doesn't show up, check the keymap editor or Zed's log for an unknown action or a conflicting mapping.
