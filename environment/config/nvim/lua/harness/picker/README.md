# Session picker

The session picker is the swarm control center: one list of the live agent sessions in this directory, the stored sessions you can resume, and the agents a new session can start on. It refreshes every 400 ms.

## Opening it

- `<leader>.` or `<leader>as` runs `require("harness").switch()`.
- `:Harness` with no arguments does the same.
- The status line opens it when it cannot choose a single session for you.

## Starting a swarm

Start a swarm from a transcript with `/swarm <goal>`, or `/swarm` alone to use the current conversation. That session becomes the lead and starts members with `session_new`. The picker then watches the swarm as a tree and steers it.

## Layout

A full-screen popup with four bands:

1. **Title row**: `Harness  Sessions N    New session N`; the active mode is highlighted. On the right, a summary of the swarm: `N live`, `N working`, `N need you`, and total cost. While filtering it shows `X of Y` instead.
2. **Filter row**: `> ` plus the text you type. Rows filter as you type.
3. **List and right pane**:
   - The list has **Live** and **Recent** sections. Live rows form a tree: a lead session, its child sessions, and its subagents. Fold markers hide a swarm. Rows sort by urgency: waiting, then unread, then running, then most recently seen.
   - Live rows show `STATE`, `MODEL`, `COST`, and `TIME` columns under `SESSION` when there is room. `TIME` is this turn's elapsed time; `—` means none.
   - **Recent** holds stored sessions that are not open. Picking one resumes it.
   - The right pane stacks **detail** over **preview**. Detail shows the session key and title, with the state as a badge on the title line, then model, cost, elapsed time, `asks` when waiting, `now` when working, the last three mail threads, and lead/member counts. Preview shows the last two turns of the transcript, or `no turns yet`.
4. **Footer**: key hints for the current mode. Essential hints always stay; others drop as the window narrows. `<C-k>` shows every hint.

## What the states mean

The STATE column uses these words:

| State       | Meaning                       |
| ----------- | ----------------------------- |
| `queued`    | starting or queued to start   |
| `idle`      | no turn is running            |
| `working`   | a turn is in progress         |
| `needs you` | waiting for your answer       |
| `done`      | finished, cancelled, or ended |
| `failed`    | the turn failed               |

The detail badge can also say `starting`, `cancelled`, or `ended`.

## Keys

| Key                                          | Action                                                 |
| -------------------------------------------- | ------------------------------------------------------ |
| `<CR>`                                       | Open the selected session, or start the selected agent |
| `<Tab>`, `<S-Tab>`                           | Switch between sessions and the new-session agents     |
| `<C-n>`, `<C-p>`, `<Down>`, `<Up>`, `j`, `k` | Move down or up                                        |
| `<C-s>`                                      | Message the selected live session                      |
| `<C-g>`                                      | Open the selected live session's mail                  |
| `<C-f>`                                      | Fork the selected session                              |
| `<C-x>`                                      | Delete the selected stored session (press twice)       |
| `<C-t>`, `za`                                | Fold or unfold the swarm under a session               |
| `zo`, `l` / `zc`, `h`                        | Unfold / fold the swarm                                |
| `<C-k>`, `?`                                 | Show or hide every key hint                            |
| `<Esc>`, `<C-c>`, `q`                        | Close, or leave compose for the search                 |

While composing a message, `<CR>` sends it and `<Esc>` returns to the search.
