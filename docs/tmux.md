# The tmux multiplexer

External constraints on the program-status bridge — what the code cannot say.

| Constraint | Consequence |
| --- | --- |
| A pane carries one pipe | `pipe-pane` replaces the pane's pipe; the bridge opens a collector only on a pane with no pipe, so a pane piped elsewhere reports nothing |
| The feature-detection probe cannot be won | tmux answers DA1 itself before any collector can reply; a program that reports only when the reply precedes DA1 stays silent inside tmux and publishes its state another way |
| The terminal owns "seen" | `done` and `error` stay advertised until the outer terminal stops showing them |
| Free text passes through | `msg` and `title` are checked against the protocol's value set and sizes, then forwarded; the terminal refuses text it cannot decode |
| Client terminals are written directly | the report goes to `#{client_tty}`, outside tmux's own output |
| Control-mode clients are skipped | a `tmux -C` client carries the control protocol on that terminal |
| Hooks reach the running server on the next source | a server that outlives the generation picks the bridge up when its config is re-read |
