---
name: mortimer-ci
description: Work with mortimer-ci, the CI on mortimer that builds Gerhard's repos. Use after pushing to a repo that has a .ci/ folder (follow or wait for the build, read why it failed, queue a rebuild), when a pull request shows the mortimer-ci check, before merging, and when adding or changing a repo's CI (.ci/Containerfile or .ci/check), which you try locally with this skill's try script before pushing.
---

# mortimer-ci

mortimer-ci is the CI on mortimer, the household's server. Its why: **every agent gets fast
feedback it can trust on the code it pushes.** Every push to any branch of one of Gerhard's GitHub
repos that has a `.ci/` folder is built, and so are the repos on mortimer's own git server that its
config lists. The result shows on GitHub as the commit status `mortimer-ci`, so pull requests show
it as a check.

A build ends in one of three results:

- **passed**: the check said yes.
- **failed**: the check said no. Your code, or the check, needs fixing. Read the log's end.
- **error**: CI itself broke (a fetch failed, the image did not build for CI's reasons, mortimer
  restarted). Not your code's fault: queue the commit again, and tell Gerhard if it repeats.

## After a push

```sh
ssh mortimer-agent mortimer-ci watch <repo> "$(git rev-parse HEAD)"   # the log live, then the result
ssh mortimer-agent mortimer-ci wait <repo> "$(git rev-parse HEAD)"    # only the result
```

Both wait up to three minutes for the build to be queued, and exit 0 for passed, 1 for failed, 3
for error. The repo's name is its GitHub name in lower case. Other commands, over the same SSH:

- `builds <repo>`: its builds, newest first. `show <id>`, `log <id>`, `watch <id>`, `wait <id>`.
- `queue <repo> <commit>`: build a full commit hash again. Only commits on one of the repo's
  branches are built.
- `artifacts <id>`: what the check left in `/artifacts`, such as a failed test's picture; kept
  seven days. `get <id> <path>` prints one to stdout:
  `ssh mortimer-agent mortimer-ci get 42 visuals/diff.png > diff.png`.
- `status`: CI's own health in one line.
- Options go after the command: `mortimer-ci show --json 42`.
- `ssh mortimer-agent mortimer-ci mcp` serves the same as MCP tools (`builds`, `show`, `log`,
  `wait` by ID or by repo and commit, `queue`, `artifacts`).

Without `mortimer-agent` in `~/.ssh/config`, read the result on GitHub instead:
`gh api "repos/{owner}/{repo}/commits/<sha>/status"` (the `mortimer-ci` entry; its description
names the build, as in `failed: mortimer-ci log 42`).

**Merge only when `mortimer-ci` is green** on the exact commit that merges. Use the repo's own
merge script if it has one (aramam's `scripts/merge.sh`), and otherwise merge the way its history
does (`git log`: squash, merge commits, or a straight line). A red build stops the line: fix it
first.

## Adding CI to a repo

A push of a commit with `.ci/Containerfile` is enough: CI finds the repo within seconds and serves
it from then on. Nothing on mortimer changes. Keyboard firmware (keyboard_firmware, zmk-config)
stays on GitHub Actions, and Regncon's repos have their own CI.

1. **Use the repo's own check command.** CI runs the same command an agent runs locally (often
   `./check`); if the repo has none, add one first. The Containerfile only prepares the tools.
2. **Write `.ci/Containerfile`,** in this shape:

   ```dockerfile
   # <repo>'s check on mortimer-ci: <command>, in Arch from Omarchy's mirror so the tools match
   # the laptops. -Syuu, not -Syu: the archlinux image is often newer than the mirror, and only
   # -uu brings it back to the mirror's versions.
   FROM docker.io/library/archlinux:latest
   # When the mirror last moved, passed by CI: the packages are installed again when it changes.
   ARG MIRROR_LASTUPDATE
   RUN echo 'Server = https://stable-mirror.omarchy.org/$repo/os/$arch' > /etc/pacman.d/mirrorlist \
    && pacman -Syuu --noconfirm --needed --disable-download-timeout <packages>
   # Go: never download another toolchain than the mirror's.
   ENV GOTOOLCHAIN=local
   WORKDIR /src
   # Dependency manifests first, so dependencies are cached until they change.
   COPY go.mod go.sum ./
   RUN go mod download
   COPY . .
   CMD ["./check"]
   ```

   Each step is cached until it or a step before it changes, so put what changes least first:
   packages, then dependencies, then the code. The package step also runs again whenever
   Omarchy's mirror moves: CI passes its `lastupdate` as `MIRROR_LASTUPDATE` (D-029). Its
   downloads are kept outside the image (D-028), so do not end it with `pacman -Scc`, which
   would empty that shared folder. Compiled code is never cached, between builds or in an image
   step: every build compiles from scratch (D-027).
   **Leave what explains a failure in `/artifacts`:** an empty folder every check gets, kept with
   the build whatever its result (mortimer-ci's D-031). A failed picture test's actual picture, a
   report, a built file an agent wants. At most 3 GB a build.
3. **Try it before pushing:** `~/.claude/skills/mortimer-ci/try` from inside the repo builds and
   runs the check the way CI does. Fix what fails there; each round on CI costs a push.
4. **Point the repo's AGENTS.md here** in one line where it describes its checks, and remove a
   GitHub workflow that ran the same checks. If a merge script waited on that workflow, make it
   wait on the `mortimer-ci` status instead.

### CI's copy is not a checkout

Every first run in the rollout failed on one of these. `try` reproduces them.

- **No `.git` folder.** CI builds from the commit's files alone. `git rev-parse --show-toplevel`
  and `git ls-files` fail; use `cd "$(dirname "$0")"` and plain file lists.
- **No home configuration.** Nothing is stowed, nothing is logged in. A test must load the code
  under test from the repo, not from `~/.config` (dotfiles' Neovim tests did, and passed on the
  laptop while testing the stowed copy).
- **Only the image's tools.** A script that checks for `gh`, `rg` or `jq` needs them installed,
  even when the tests never call them.
- **Only the repo's files, and resources.** A test that needs licensed files the repo may not
  hold, such as a game's own code, reads them from `/resources`, mounted read-only in every check
  (mortimer-ci D-025, D-026). beamNG's Containerfile sets `ENV BEAMNG_GAME_DIR=/resources/beamng`.
  Never commit such files. An agent on the machine that has them puts them on mortimer, and
  again after they change (a game update):
  `tar -C <game> -c lua/common | ssh mortimer-agent mortimer-ci resource put beamng`.
  `ssh mortimer-agent mortimer-ci resources` lists them. To `try` such a check, set
  `CI_RESOURCES` to a folder laid out the same way. Never a secret in a resource: every check
  reads them all.
- **No private dependencies.** A check cannot fetch another private repo (a Go module from a
  private cinmay repo, say): it gets no token, and CI's tokens each reach one repo only. A repo
  that depends on one needs Gerhard's call first: make the dependency public, or vendor it.
- **Root.** The check runs as root inside its container, and root may write anywhere, so a test
  that a folder cannot be written fails. Run it as a user, as nadatanu's Containerfile does:
  `RUN useradd --create-home checker && install -d -o checker /src`, `USER checker`, and
  `COPY --chown=checker . .`.
- **No display and no GPU.** Tests that open a window or draw need `xvfb-run --auto-servernum`
  (packages `xorg-server-xvfb xorg-xauth mesa`), and OpenGL is Mesa's software renderer. Pictures
  compared with references must be drawn by that renderer on the laptops too
  (`LIBGL_ALWAYS_SOFTWARE=1` for those tests; nadatanu's D-071): each GPU rounds edges its own way,
  while the software renderer drew the same pixels on the laptop and on mortimer.
- **5 GB of memory for all builds together, and no swap.** Builds run two at a time, and the
  household comes first: when memory runs out, a build's processes are killed first, and the build
  ends in error ("the check ran out of memory"), not failed. A C++ compile can take 1 GB, so set
  the number of compilers from measured memory, never one per core: nadatanu's check peaks at
  3.4 GB with `ENV CMAKE_BUILD_PARALLEL_LEVEL=4` (`make -j4` alike). `try` sets the same ceiling.
- **No secrets.** The check never gets a token or key. It reaches the internet, but not the home
  network or mortimer's services.
- **Limits:** 30 minutes and 50 MiB of log; then the build fails.

### A check that runs Podman itself

Instead of a Containerfile, an executable `.ci/check` runs directly on mortimer, outside a
container, where it can start containers itself (mortimer-ci D-018, D-023). Choosing it needs nothing
on mortimer: CI runs it on its direct runner, as a user of its own (`ci-direct`), with the same
firewall and 1 GB of memory. It runs with mortimer's tools (bash, tar, podman) instead of an image
of its own, and every direct check shares that user, so use it only for a check that must start
containers itself, as homeassistant-config's does. A repo has one of the two files, never both.
`try` runs it with an empty home folder.

## More

mortimer-ci's code and decisions: `git@mortimer.lan:repos/mortimer-ci.git` (`AGENTS.md`,
`docs/decisions/`). Deploying it goes through the mortimerconfig session; agents never change
mortimer.
