---
name: tidsbanken-mirror
description: Set up, sync and search ~/tidsbanken-mirror, the read-only copy of every repository in the Tidsbanken GitHub organization, with active repositories in repos/ and archived ones in _Archived/. Use when searching or reading code across Tidsbanken repositories, when looking for how something used to be solved in an archived repository, when setting up a new work computer, when INDEX.md is more than a day old and current code matters, or when a sync fails or stops at the safety limit.
---

# Tidsbanken code mirror

`~/tidsbanken-mirror` is the agents' copy of every repository in the `Tidsbanken` organization,
for searching and reading across repositories. The user's own clones in `~/repos` are theirs: they
work there, and agents change code there only when the user asks. Nobody develops in the mirror.

```
~/tidsbanken-mirror/
  repos/<name>/      every active repository: the code as it is today
  _Archived/<name>/  every archived repository: no longer maintained or deployed
  INDEX.md           every repository, active and archived in separate sections, and the sync time
  README.md          the rules for sessions started in the mirror; CLAUDE.md imports it
```

`sync.sh` next to this file writes all of it, so a run on an empty machine builds the whole mirror.
`sync.test.sh` tests it without network.

## Searching

- Find the repository first: `tb-home/repos/` says what each repository is for, `INDEX.md` lists
  them all with description, branch and last push.
- Search `repos/` for how the system works today: `rg --type cs 'ContextFactory.Create<' repos/`.
- Add `_Archived/` only for history or an old solution: `rg 'Visma' repos/ _Archived/`. Say that a
  hit is archived code, and never present it as how the system works now.
- Active clones are on `sandkasse` when it exists, otherwise the default branch. Every remote branch
  is fetched, so read others without switching: `git -C repos/<name> show origin/master:<path>`.
- Do not edit, build, run tests or run scripts in the mirror. Check what you found against the
  user's clone in `~/repos/<name>` before relying on it; it may be on another branch.

## Setting up a machine

1. **Tools:** `git`, `gh`, `jq` and GNU `xargs`.
2. **GitHub login:** `gh auth status` must show an account in the Tidsbanken organization.
3. **Run** `~/.claude/skills/tidsbanken-mirror/sync.sh` in the background. A first run clones
   about 400 repositories (about 6 GB on disk, most of it archived) and takes a few minutes.

## Syncing

Run the same command when `INDEX.md` is more than a day old and current code matters. A run:

- clones new repositories and resets every active clone to GitHub, discarding local changes
- moves a repository that was archived to `_Archived/`, and back to `repos/` if it is un-archived
- fetches an archived clone only when it is first cloned or moved, since it no longer changes
- removes clones of repositories that were deleted or renamed; a renamed one arrives under its new
  name
- leaves any folder that is not a clone from the organization alone

The exit code is 1 when a repository failed or the safety limit stopped the run.

- **Failed:** the reason is in `.sync-log/<name>.err`. Show it.
- **Safety limit:** a run that would remove more than 20% of the clones stops before removing
  anything, so a bad listing from GitHub cannot wipe the mirror. Show the list it printed and ask
  the user before rerunning with `FORCE=1`.

## Changing the script

Write the test first in `sync.test.sh` (given-when-then, one behavior each), then run
`./sync.test.sh` from this folder. Settings are environment variables, listed at the top of
`sync.sh`.
