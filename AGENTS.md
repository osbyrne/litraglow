# Agent Guidelines

## Version Control (Jujutsu)

Use `jj` (Jujutsu) instead of `git` for all version control operations in this repository.

- Do not run `git` commands directly unless a tool strictly requires git plumbing with no `jj` equivalent.
- If `.jj/` is not yet present in a fresh clone, initialize a colocated workspace first with `jj git init --colocate`.
- Pass `--no-pager` (or set `PAGER=cat`) for non-interactive output when inspecting history or diffs.
- Common equivalents:
  - Inspect state and history: `jj status`, `jj diff`, `jj log`
  - Record work: `jj describe -m "<message>"`, `jj new`, `jj commit -m "<message>"`
  - Reorganize changes: `jj squash`, `jj rebase`, `jj split`, `jj undo`
  - Sync with remote: `jj git fetch`, `jj bookmark set <branch> -r <rev>`, `jj git push --bookmark <branch>`
