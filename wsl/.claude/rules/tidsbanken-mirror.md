# Tidsbanken code mirror

`~/tidsbanken-mirror` is a read-only copy of every active repository in the `Tidsbanken` GitHub organization. Use it to search and read code across repositories: to find where something is used, how other repositories solve a problem, or which repository owns a feature. Read its `README.md` before the first real use.

- `INDEX.md` lists every repository with description, language, last push and checked-out branch. Start there to find the right repository, for example `grep -i 'payroll' ~/tidsbanken-mirror/INDEX.md`.
- `repos/<name>/` holds one clone per repository, on `sandkasse` when it exists, otherwise the default branch. Read other branches without switching: `git -C repos/<name> show origin/master:<path>`.
- Search with `rg`, for example `rg --type cs 'ContextFactory.Create<' ~/tidsbanken-mirror/repos/`.

Rules:

1. Never edit, commit, build, run tests or run scripts inside the mirror. Every sync discards local changes.
2. Development happens in the developer's own clone, usually `~/repos/<name>`, which may be on another branch. Check code found in the mirror against that clone before relying on it.
3. Check the sync time on the first lines of `INDEX.md`. If it is more than a day old and current code matters, run `~/tidsbanken-mirror/sync.sh` or say that the code may be out of date.
4. Archived repositories are not mirrored; read them with `gh` (see the mirror's `README.md`).
