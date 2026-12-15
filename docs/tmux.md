# The tmux multiplexer

External constraints on the program-status bridge — what the code cannot say.

| Constraint | Consequence |
| --- | --- |
| A pane carries one pipe | `pipe-pane` replaces the pane's pipe; the bridge opens a collector only on a pane with no pipe, so a pane piped elsewhere reports nothing |
| The feature-detection probe cannot be won | tmux answers DA1 itself before any collector can reply; a program that reports only when the reply precedes DA1 stays silent inside tmux and publishes its state another way |
| The terminal owns "seen" | `done` and `error` stay advertised until the outer terminal stops showing them |
| `state=clear` with no id is terminal-wide | a pane that reports nothing while focused clears every record on that terminal, including one a passthrough-wrapped pane wrote directly |
| Free text passes through | `msg` and `title` are checked against the protocol's value set and sizes, then forwarded; the terminal refuses text it cannot decode |
| Client terminals are written directly | the report, the progress indicator and the notification go to `#{client_tty}`, outside tmux's own output |
| Control-mode clients are skipped | a `tmux -C` client carries the control protocol on that terminal |
| Hooks reach the running server on the next source | a server that outlives the generation picks the bridge up when its config is re-read |
| Notifications are the terminal's to allow | iTerm2 posts an escape-sequence alert only with Notification Center Alerts on and Filter Alerts ▸ "Send escape sequence-generated alerts" enabled for the profile |
| A notification is per transition | the pane's state, kind, id and message decide it; progress updates and repeated reports post nothing |
