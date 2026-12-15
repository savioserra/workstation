# The tmux multiplexer

The pane border's program-status line is drawn from the workstation pubsub:
`workstation-tmux-adapter` publishes what the panes report and what the server
says, `workstation-tmux-render` (a stream consumer of the bus) writes the pane
options, the client terminals' status and the notifications.

| Publisher | Key | Carries |
| --- | --- | --- |
| `agent.state` | pane id | the pane's records and the most urgent one |
| `pane.state` | pane id | session, window, index, width, title, active |
| `client.state` | client tty | its pane, session, creation, flags, control mode |
| `tmux.server` | socket | pid, host, sessions, the live pane and client sets |

| Source | What it feeds |
| --- | --- |
| one collector per pane (`pipe-pane -O`) | that pane's output: every `OSC 7501` report and `OSC 133;A` prompt mark |
| hooks (`pane-title-changed`, `client-attached`, `client-detached`, `client-focus-in`, `client-focus-out`) | what a pane's output cannot say |
| a poll | the server pid, the pane and client sets, the collectors |

External constraints — what the code cannot say.

| Constraint | Consequence |
| --- | --- |
| A pane carries one pipe | `pipe-pane` replaces the pane's pipe; a collector is opened only on a pane with no pipe, so a pane piped elsewhere reports nothing |
| A collector of an earlier bridge is adopted | the adapter takes over a pane whose pipe is the previous bridge's collector for this server; any other pipe is left alone |
| No control-mode connection | a `tmux -C attach` per session ended the active pane's shell when a terminal client attached; the adapter reads panes through pipes instead |
| The feature-detection probe cannot be won | tmux answers DA1 itself before the program can reply; a program that reports only when the reply precedes DA1 stays silent inside tmux and publishes its state another way |
| The terminal owns "seen" | `done` and `error` stay advertised until the outer terminal stops showing them |
| `state=clear` with no id is terminal-wide | a pane that reports nothing while focused clears every record on that terminal, including one a passthrough-wrapped pane wrote directly |
| Free text passes through | `msg` and `title` are checked against the protocol's value set and sizes, then forwarded; the terminal refuses text it cannot decode |
| Client terminals are written directly | the report, the progress indicator and the notification go to `#{client_tty}`, outside tmux's own output |
| Control-mode clients are skipped | a `tmux -C` client carries the control protocol on that terminal |
| The bus retains the state | a restarted render consumer is replayed the current pane, client and agent state before it draws |
| Notifications are the terminal's to allow | the outer terminal's own notification setting gates the `OSC 9` report |
| A notification is per transition | the pane's state, kind, id and message decide it; progress updates and repeated reports post nothing |
