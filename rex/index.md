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
| `s` | Send it a prompt. Refused while it waits on a dialog, because Enter would approve it |
| `x` | Interrupt it |
| `o` | `open @path[:line]` in `$VISUAL` or `$EDITOR`, in a split |
| `:` | Command line: `open @path`, `argon <task>` |
| `q` | Close the board |

Paths start at the selected agent's directory. `~/` and `/` also work. Tab completes a path. Enter takes the highlighted match unless the typed path exists.
