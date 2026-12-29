---
kind: index
name: rex
description: Rex config and the agent board, a custom Rex block.
---

`~/.config/rex/init.lua` and `~/.config/rex/agents.lua` are links to the files here. Home Manager makes the links (detachtools, `hm/default.nix`).

`agents.lua` needs Rex server 1.1 or later. Rex has not documented `rex.block_type` yet, so an update can break it.

Open the board with `rex block new com.aarnphm.agents.board`. After an edit, run `rex config reload`.

| Key | Action |
| --- | --- |
| `j` / `k` | Select an agent |
| `enter` | Go to its pane |
| `n` | Start `cl opus` (`c`), `chat` (`x`) or `argon` (`a`). `tab` picks the machine, `enter` opens a tab, `s` a split |
| `s` | Send it a prompt. Refused while it waits on a dialog, because Enter would approve it |
| `x` | Interrupt it |
| `o` | `open @path[:line]` in `$VISUAL` or `$EDITOR`. `enter` docks it to the left of the board, `ctrl+f` floats it. A directory opens in the Rex file browser |
| `:` | Command line: `open @path`, `argon <task>` |
| Trackpad, `ctrl+u` / `ctrl+d`, `pageup` / `pagedown` | Scroll the preview. `G` returns to live |
| `q` | Close the board |

Paths start at the selected agent's directory. `~/` and `/` also work. Tab completes a path. Enter takes the highlighted match unless the typed path exists. `fd` lists the tree once, in the background, when the command line opens (`rg --files` if there is no `fd`), and `rg` matches what you type as a regex. Until the list is ready, in the home directory, and on another machine, paths complete one directory at a time.

The machines come from the server's host list (`rex api call hosts.list '{}'`). An agent started on one shows in this session and on this board. It starts in the same directory under that machine's home, or in home if that does not exist. `cl` and `chat` are zsh functions, so the machine needs zsh-dix.

The preview is a copy of the pane in its own colors. Rex cannot draw one live pane in two places, so `enter` goes to the real one. A full-screen agent, such as Claude Code, keeps no history in Rex. Scrolling then goes to the agent itself, and its pane moves too.

`icon.svg` is the icon. Rex has no icon field for custom blocks, so the tab title starts with `◳` instead.

The list takes the top tenth of the pane and the preview the rest.

A board can run on another machine and show here: `rex block new --host home com.aarnphm.agents.board`. It lists that machine's agents. New agents and opened files go to the selected agent's session on that machine, or to a new session if it has none, and the app switches there. If two laptops are connected and Rex does not say which one pressed the key, both apps stay put and the board says which session to look in.

`enter` moves only the app that pressed it. `enter`, `n` and `ctrl+f` are block methods with keys, because a plain key handler does not learn who pressed. Focus inside a session is shared, so two laptops that show the same session still move together.
