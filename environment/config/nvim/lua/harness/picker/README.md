# Session picker

The session picker is the swarm control center: one list of the live agent sessions in this directory, the stored sessions you can resume, and the agents a new session can start on. It refreshes every 400 ms.

## Opening it

- `<leader>.` runs `require("harness").switch()`.
- `:Harness` with no arguments does the same.
- The status line opens it when it cannot choose a single session for you.

## Starting a swarm

Start a swarm from a transcript with `/swarm <goal>`, or `/swarm` alone to use the current conversation. That session becomes the lead and starts members with `session_new`. The picker then watches the swarm as a tree and steers it.

## Layout

A full-screen popup with four bands:

1. **Title row**: `Harness  Sessions N    New session N`; the active mode is highlighted. On the right, a summary of the swarm: `N live`, `N working`, `N need you`, and total cost. While filtering it shows `X of Y` instead.
2. **Filter row**: `> ` plus the text you type. Rows filter as you type.
3. **List and right pane**:
   - The list has a **Live** section, then the stored sessions grouped by age: **Today**, **This week**, **Older**. Empty groups are hidden, and the groups drop away while filtering. Live rows form a tree: a lead session, its child sessions, and its subagents. Fold markers hide a swarm. Rows keep their place: sessions in the order they started, subagents in the order they appeared. State changes never move a row; the STATE column, the row's indicator and the title's `need you` count show what needs attention.
   - Live rows show `STATE`, `MODEL`, `COST`, and `TIME` columns under `SESSION` when there is room. `TIME` is this turn's elapsed time; `—` means none.
   - The age groups hold stored sessions that are not open. Picking one resumes it. The picker shows the last list it saw at once and refreshes it from the agents in the background.
   - The right pane is the live transcript of the selected session: its last two turns, streamed as they arrive, or `no turns yet`. It keeps the running status in view below the last line. `<C-d>`/`<C-u>` scroll it; while scrolled up it stays put as text streams in, and it follows the end again once you scroll back down or pick another session. On a stored session, an agent, or the `New session` row it describes that row instead.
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
| `<C-d>`, `<C-u>`                             | Scroll the transcript preview down or up               |
| `zo`, `l` / `zc`, `h`                        | Unfold / fold the swarm                                |
| `<C-k>`, `?`                                 | Show or hide every key hint                            |
| `<Esc>`, `<C-c>`, `q`                        | Close, or leave compose for the search                 |

While composing a message, `<CR>` sends it and `<Esc>` returns to the search.
