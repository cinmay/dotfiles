---
name: personal-repos
description: Set up, sync and work in ~/personal, the workspace with a clone of every active repository of the user's own GitHub account (cinmay) and the Regncon organization, kept for agents to work in on every machine with these dotfiles. Use when the user wants their personal or Regncon repositories on a machine, asks to clone, update or sync them, before work that spans several of them, when ~/personal/_local/last-sync is missing or more than a week old, or when a sync reports a conflict, block or orphan.
---

# Personal repositories

`~/personal` holds a clone of every active repository of `cinmay` and `Regncon`, side by side, so
agents can find, read and change any of them. Agents on several machines work there and the user
does not work in it by hand, so every clone must stay pullable: pull before starting, commit and
push as you go. The generated `~/personal/AGENTS.md` maps the repositories and repeats these rules
for every session started there.

```
~/personal/
  <repo>/            every active repository, and nothing else
  dotfiles -> …      the dotfiles clone stow uses, wherever it lives on this machine
  _local/            anything that is not a clone; worktrees in _local/worktrees/<repo>-<topic>
  AGENTS.md          repo map and rules, generated; CLAUDE.md imports it
```

`~/personal` is the agents' domain. The user's own clones, such as those in `~/Documents` or
`~/Work`, are theirs: the workspace never links to them, and agents do not work in them. The
dotfiles are the one exception, because stow uses that clone's files directly, so a second clone
would hold changes that never take effect. The script finds the dotfiles clone from its own
location and links it. Any other link in `~/personal` is reported as `blocked`.

`sync.sh` next to this file does all of it, and `sync.test.sh` tests it without network.

## Setting up a machine

1. **Tools:** `git`, `gh` and `jq`. On Omarchy, install missing ones with `pacman` and add them to
   `packages.txt` in the dotfiles.
2. **GitHub login:** `gh auth status` must list `cinmay`. It need not be the active account: the
   script asks for that login by name. Without it, the user runs `gh auth login` (it opens a browser).
3. **SSH:** `ssh -T git@github.com` must answer `Hi cinmay!`. It exits with 1 even then, because
   GitHub offers no shell; read the answer, not the exit code. If it names another account, the
   clones of private repositories fail; tell the user rather than changing their SSH setup.
4. **Run** `~/.claude/skills/personal-repos/sync.sh` in the background. A first run clones about
   40 repositories (about 1.5 GB on disk). Report the summary line and every line that is not `cloned`,
   `linked` or `updated`.

The work PC is not set up: its SSH key belongs to the work account.

## Syncing

Run the same command. Once everything is cloned, it fetches and rebases, which takes under a
minute. It never deletes anything and never touches a repository with uncommitted changes. The
exit code is 1 when anything `failed` or hit a `conflict`.

| Status | Meaning | What to do |
|---|---|---|
| `skipped` | Uncommitted changes or a detached HEAD, so not updated | Usually another session at work. Mention it; do not commit or stash someone else's changes. |
| `conflict` | Local commits conflict with GitHub; the rebase was aborted, the clone is as it was | Resolve it when working in that repository: `git pull --rebase`, fix, continue, push. |
| `branch` | Not on the default branch, or the branch has no upstream | A branch deleted on GitHub was probably merged: offer to switch back to the default branch. A branch never pushed holds work only on this machine: push it or ask. |
| `blocked` | A folder has the repository's name but is not its clone, or is a link to a clone outside the workspace | For a link, remove the link (only the link) and sync again to get a clone of its own. For a folder, ask the user what it is; it probably belongs in `_local/`. |
| `orphan` | A folder is not an active repository on GitHub | Tell the user; the repository was archived, renamed or deleted. Never delete it yourself. |
| `kept` | `AGENTS.md`, `CLAUDE.md` or `.ignore` was not written by the script | Show the user the difference and let them choose. |
| `failed` | Clone or fetch failed | Show the reason. A permission error usually means SSH does not reach GitHub as `cinmay`. |

## Changing the script

Write the test first in `sync.test.sh` (given-when-then, one behavior each), then run
`./sync.test.sh` from this folder. The owners and the commit identity are at the top of `sync.sh`,
and the repo map's text is in its `repo_map` function.
