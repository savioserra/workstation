# Documentation instructions

- A doc carries what the code cannot say: purpose, laws that span modules, operator steps outside the tree, external constraints, what a lane cannot prove.
- What the code does is read in the code. No option values, versions, settings tables, file inventories, tool or consumer lists in a doc — a restated list drifts from the code it copies. Point at the owning path, or give the command that answers (`workstation help`, `workstation selected`, `git grep …`).
- A reason tied to one line is a comment beside that line, not a doc entry.
- Tables, bullets and commands; current behavior only, history lives in Git.
- Root `AGENTS.md` is the short operating contract; scoped files add local rules only. `index.md` is navigation, not another policy list.
- Update path references in the same change as code moves.
