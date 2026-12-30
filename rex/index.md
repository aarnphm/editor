---
kind: index
name: rex
description: Rex config and the agent board, a custom Rex block.
---

`~/.config/rex/init.lua` and `~/.config/rex/agents.lua` are links to the files here. Home Manager makes the links (detachtools, `hm/default.nix`).

`agents.lua` needs Rex server 1.1 or later. Rex has not documented `rex.block_type` yet, so an update can break it.

Open the board with `rex block new com.aarnphm.agents.board`. It takes the place of the shell you typed that in. The shell stays if it has a background job or runs something else, if the board opens in another tab, or if the board runs on another machine (`--host`). After an edit, run `rex config reload`. A board that is already open runs the new code but keeps its old list of methods, so close and reopen it after you add a method or a key.

| Key | Action |
| --- | --- |
| `j` / `k` | Select an agent |
| `h` / `l`, or a click | Pick another pane in its tab, such as an editor beside it |
| `enter` | Go to the picked pane, or to the agent |
| `n` | Start an agent in three steps: the agent (`c` for `cl`, `x` for `chat`, `a` for `argon`; `tab` picks the machine), its extra arguments, then the directory. `enter` opens a tab, `ctrl+s` a split, `ctrl+o` a new session named after the agent and the directory, `esc` goes back a step |
| `i` | Type straight into the picked pane. Every key goes to its program until `ctrl+]` (or `ctrl+\`), or a click |
| `s` | Give out a task: type it, and a model proposes which agent and model should do it, with the reason. `enter` starts it, `esc` goes back to change the arguments or the agent |
| `x` | Interrupt it |
| `o` | `open @path[:line]` in `$VISUAL` or `$EDITOR`. `enter` docks it to the left of the board, `ctrl+f` floats it. A directory opens in the Rex file browser |
| `:` | Command line. It lists the commands: `open path`, `argon task`, `cl prompt` and `chat prompt`. `tab` or `enter` completes a name. Agents start in a split. `:q` quits |
| Trackpad, `ctrl+u` / `ctrl+d`, `pageup` / `pagedown` | Scroll the preview. `G` returns to live |
| `q` | Close the board. If it is alone in its tab, a shell takes its place, so the tab stays. A board that runs on another machine cannot see the tab, so it asks for a second `q` |

Paths start at the selected agent's directory. `~/` and `/` also work. Tab completes a path. Enter takes the highlighted match unless the typed path exists. `fd` lists the tree once, in the background, when the command line opens (`rg --files` if there is no `fd`), and `rg` matches what you type as a regex. Until the list is ready, in the home directory, and on another machine, paths complete one directory at a time.

The arguments split like a command line, so quotes work, but nothing in them runs. `cl` and `chat` take a model, flags, or `model -- flags`: `sonnet`, `--resume`, `sonnet -- --resume`. The directory starts as the selected agent's, and `tab` completes it.

The machines come from the server's host list (`rex api call hosts.list '{}'`). An agent started on one shows in this session and on this board. It starts in the same directory under that machine's home, or in home if that does not exist. `cl` and `chat` are zsh functions, so the machine needs zsh-dix.

The preview is a copy of the agent's whole tab in its own colors, with every pane where it is in the real tab, floating ones too. Panes are cropped to fit: an agent or a shell shows its last lines, an editor its first. Scrolling moves the picked pane. `x`, `o` and `n` always use the agent. Rex cannot draw one live pane in two places, so `enter` goes to the real one. A full-screen agent, such as Claude Code, keeps no history in Rex. Scrolling then goes to the agent itself, and its pane moves too.

`icon.svg` is the icon. Rex has no icon field for custom blocks, so the tab title starts with `◳` instead.

`i` gives the program the real keys, so slash commands, `@` file completion, history, `shift+enter` and permission dialogs work as they do in the pane. The preview then follows it 20 times a second, with its cursor. `ctrl+c` and `esc` also go to the program.

The list takes the top tenth of the pane and the preview the rest.

A board can run on another machine and show here: `rex block new --host home com.aarnphm.agents.board`. It lists that machine's agents. New agents and opened files go to the selected agent's session on that machine, or to a new session if it has none, and the app switches there. If two laptops are connected and Rex does not say which one pressed the key, both apps stay put and the board says which session to look in.

`enter` moves only the app that pressed it. `enter`, `n`, `i` and `ctrl+f` are block methods with keys, because a plain key handler does not learn who pressed. Rex runs the `enter` method for `shift+enter` too, so the variants have methods of their own. Focus inside a session is shared, so two laptops that show the same session still move together.

## Giving out tasks

`s` runs `route`, which asks Haiku to pick one entry of `routes.json` (about 3 seconds and $0.0005). Edit `routes.json` to add a model or to say better what it is for. Nothing starts until you press `enter`.

Every start is recorded in `~/.local/state/agent-board/routes.jsonl` on the machine that runs the board, with the task text. When you change the proposal, the last 12 such corrections go into the next choice.

`route` works without the board too: `echo "fix the flaky test" | ~/.config/nvim/rex/route` prints the agent and arguments that `start` takes. `REX_ROUTE_MODEL` picks another model to choose with.

## Methods for agents

An agent can use the board through the Rex API, like the Rex file browser. Find the board, read what it offers, then call a method:

```bash
rex block ls -A | grep agents.board
rex block call -b BOARD shortcuts
rex block call -b BOARD start '{"agent":"cl","dir":"~/workspace","prompt":"Fix the failing test"}'
rex block call -b BOARD read '{"block_id":"8d84b2e","lines":40}'
```

| Method | Arguments | What it does |
| --- | --- | --- |
| `list` | | Every agent, with its state and the panes in its tab |
| `selected` | | The selected agent |
| `read` | `block_id`, `lines` | The last lines of a pane as plain text |
| `machines` | | The names that `start` takes |
| `shortcuts` | | What a person can do, with the keys and the method for each |
| `select` | `block_id` | Select an agent |
| `select_next`, `select_previous` | | Move the selection |
| `select_next_pane`, `select_previous_pane` | | Pick another pane in the agent's tab |
| `start` | `agent`, `args`, `prompt`, `machine`, `dir`, `where`, `focus` | Start an agent in a tab, a split or a new session (`where`) |
| `prompt` | `block_id`, `text`, `replace` | Send a prompt. Refused while the agent waits on a dialog |
| `interrupt` | `block_id` | Press escape in a working agent |
| `open` | `path`, `block_id`, `where`, `focus` | Open a file in the editor or a directory in the file browser, docked left or floating |
| `go_to` | `block_id` | Show the agent's pane in the app |
| `scroll`, `follow` | `lines` | Scroll the preview, or return it to live |
| `reload` | | Read the agents again now |

- `select`, `read` and `go_to` also take another pane in an agent's tab, such as an editor.
- `block_id` can be the last characters of the id. Without it, a method uses the selected agent, which a person can change at any time, so agents should pass it.
- `start` and `open` return the new `block_id`. They leave the focus alone unless `focus` is true, so a person who is typing is not interrupted.
- `prompt` also sends what is already in the input box. After `interrupt`, pass `"replace": true`, because Claude Code puts the interrupted prompt back in the box.
- `enter`, `new`, `route`, `type`, `float`, `shift_enter`, `alt_enter` and `ctrl_enter` press a key on the board. They exist for the keyboard; agents should use `go_to`, `start` and `open`.
