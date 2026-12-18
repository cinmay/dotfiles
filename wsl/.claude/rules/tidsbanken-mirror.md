# Tidsbanken code mirror

`~/tidsbanken-mirror` is a read-only copy of every repository in the `Tidsbanken` GitHub organization, for agents to search and read code across repositories: where something is used, how other repositories solve a problem, which repository owns a feature. The `tidsbanken-mirror` skill explains how to search, sync and set it up.

- `repos/<name>/` is every active repository: the code as it is today. Search here by default, for example `rg --type cs 'ContextFactory.Create<' ~/tidsbanken-mirror/repos/`.
- `_Archived/<name>/` is every archived repository: no longer maintained or deployed. Search it only for history or an old solution, say so when a hit comes from there, and never present it as how the system works now.
- `INDEX.md` lists every repository, active and archived in separate sections, with the time of the last sync. If that is more than a day old and current code matters, sync or say that the code may be out of date.

Rules:

1. Never edit, commit, build, run tests or run scripts inside the mirror. Every sync discards local changes.
2. `~/repos` holds the user's own clones. That is their domain: do not switch branches, move, tidy or change anything there unless they ask. Check code found in the mirror against their clone before relying on it.
