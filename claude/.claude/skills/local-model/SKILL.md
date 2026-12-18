---
name: local-model
description: Hand work to the local model on stue-pc (Inkling 2 Mini on the RTX 3090, through pi) and judge what it returns. Use when the user asks to use the local model, to run a long or open-ended task on it (optimising, exploring, summarising, triage) instead of on Claude, when a pi run hangs, comes back empty or thinks less than asked, or when GPU tests fail on stue-pc while the model is loaded.
---

# local-model

stue-pc's RTX 3090 runs a local model for agents: **Inkling 2 Mini** (Thinking Machines; 26.4B
mixture of experts, 3.4B active, Apache 2.0) in llama.cpp. It costs electricity, not tokens, and
can run for hours. Setting it up is in the dotfiles README (stue-pc); this skill is how to work
with it. Claude Code can't drive it (its subagents run only Claude models): **`pi`** is the way
in.

What it is good for, measured against haiku: equal on summarising, triage, commit messages,
exploring a repository with tools, and finding things in a long context (48K tokens, 15 of 15). It
is **unreliable on precise details**: wrong line numbers, and once a bug that wasn't there. So the
work you give it needs a judge that isn't the model: tests, a benchmark, a diff you read.

## Before a long run: discuss it first

The first run with it (the Anáhata optimiser spike, 2026-12-18) taught the most where it was least
prepared. Before anything runs unattended, discuss it with the user (for a spike, the kickoff
skill's way of starting): the question it answers, what is measured and how runs are compared (more
than one per setting), the judge, the sandbox (reviewed by an independent agent before the first
run: it is security), and what Claude reads afterwards (verdicts and winning diffs, from a script,
so Claude's cost doesn't grow with a long conversation).

What is worth measuring next, in the user's words "every cycle counts": whether the project's
engineering practices (AGENTS.md: KISS, YAGNI, no duplicated rules, the smallest change) in the
brief make its changes smaller and cleaner for the same gain. The first runs went without them
and duplicated rules.

## Is it running?

```sh
omarchy models status
omarchy models start inkling-2-mini-llamacpp-cuda   # after a reboot it isn't running; ~8 s to load
omarchy models stop inkling-2-mini-llamacpp-cuda    # frees ~23.5 GB of VRAM and up to ~11 GB of RAM
omarchy models logs -n 50 inkling-2-mini-llamacpp-cuda
curl -s -H "Authorization: Bearer $(cat ~/.config/omarchy/agent-local/key)" \
  http://127.0.0.1:11435/slots                      # is_processing: is someone using it now?
```

The endpoint is `http://127.0.0.1:11435/v1` (OpenAI-compatible; the model id is
`inkling-2-mini-llamacpp-cuda`; a Bearer key in `~/.config/omarchy/agent-local/key`). It has **one
slot**: requests queue, so one agent loop at a time, and a second loop silently waits behind the
first (check `/slots` before starting a long run). Never edit the Quadlet units under
`~/.config/containers/systemd/omarchy-agent-local*`: `omarchy models` writes them.

If it crashes on load with "no kernel image is available for execution on the device", the NVIDIA
driver is the 580xx legacy one (`pacman -Q | grep nvidia`); it needs `linux-omarchy-nvidia-open`
and `nvidia-utils` (omacom/omarchy#23619, and the README's stue-pc section).

## Calling it through pi

Use a throwaway agent dir, so the user's own pi settings stay untouched:

```sh
state=$(mktemp -d)              # this run's own dir: pi's config here, its cargo home below
agent=$state/pi-agent; mkdir -p "$agent"
cat > "$agent/models.json" <<'JSON'
{"providers": {"local": {
  "baseUrl": "http://127.0.0.1:11435/v1", "api": "openai-completions",
  "apiKey": "$LOCAL_MODEL_KEY",
  "models": [{"id": "inkling-2-mini-llamacpp-cuda", "contextWindow": 131072, "maxTokens": 32768,
              "reasoning": true, "thinkingLevelMap": {"xhigh": "xhigh", "max": "max"}}]}}}
JSON
echo '{"compaction": {"reserveTokens": 40000}}' > "$agent/settings.json"
export LOCAL_MODEL_KEY=$(cat ~/.config/omarchy/agent-local/key)   # pi reads "$NAME" from the env

pi --agent-dir "$agent" --no-session --no-mcp --no-context-files --no-extensions --no-skills \
   --no-prompt-templates --tools read,bash,edit,write \
   --model local/inkling-2-mini-llamacpp-cuda --thinking high \
   --mode json -p "$brief" < /dev/null > pi.jsonl
```

Each line there is there for a reason that cost someone a run:

- **`< /dev/null`.** `pi -p` waits for stdin when it isn't a terminal: without it, the run hangs
  until its timeout without sending anything.
- **`--thinking` and `thinkingLevelMap`.** pi sends the level as `reasoning_effort`, which the
  model's template turns into a number: minimal 0.1, low 0.2, medium 0.7, high 0.9, xhigh and max
  0.99; nothing sent is 0.9. pi's own default is **medium**, below the model's default, and
  without the map pi quietly sends xhigh and max as "high". `--thinking off` sends nothing, which
  the model treats as 0.9, not as no thinking. Pick a level on purpose and keep it fixed across
  runs you compare.
- **`maxTokens` 32768.** The reasoning and the answer share it, and the model thinks a lot: at 4K
  two answers came back empty.
- **The compaction reserve.** pi compacts when the context passes the window minus the reserve
  (16K by default), but a turn can then still ask for 32K of output and overflow the slot. 40K
  keeps room. Compaction works in `-p --no-session` mode, the summary written by the same model.
- **`--no-context-files`.** pi otherwise loads the repository's AGENTS.md and CLAUDE.md, written
  for Claude: give it a brief of its own, short and specific.
- **`--mode json`.** The whole trace, one event per line: what it ran, what it saw, and its usage.
  Plain text mode prints only the final answer.

Speed: about 2,100 tokens/s reading, 50 to 90 tokens/s writing, falling to 40 to 45 past 80K of
context. An hour's run is a hundred-odd replies.

## Sandbox it

With `bash` and `edit` it can do anything you can, and it has the network. Run it in `bwrap` as
an **allowlist**: the system read-only, the home folder an empty tmpfs, and only what it needs
mounted back. Hiding known secrets one by one always misses one: this machine has the Claude
login, Codex's, Omarchy's agent sign-ins and a browser profile in the home folder. `/run` (session
sockets, the user's bus) is hidden and the environment cleared.

```sh
git_dir=$(git -C "$worktree" rev-parse --path-format=absolute --git-common-dir)
mkdir -p "$state/cargo-home/registry"          # $state: this run's own writable dir
bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --tmpfs /run --tmpfs "$HOME" \
  --ro-bind "$HOME/.rustup" "$HOME/.rustup" --ro-bind "$HOME/.cargo" "$HOME/.cargo" \
  --bind "$state" "$state" --ro-bind "$HOME/.cargo/registry" "$state/cargo-home/registry" \
  --ro-bind "$git_dir" "$git_dir" --bind "$worktree" "$worktree" \
  --unshare-pid --unshare-ipc --die-with-parent --chdir "$worktree" --clearenv \
  --setenv HOME "$HOME" --setenv PATH "$PATH" --setenv TERM dumb \
  --setenv CARGO_HOME "$state/cargo-home" --setenv LOCAL_MODEL_KEY "$LOCAL_MODEL_KEY" \
  pi --agent-dir "$agent" ...
```

Why each mount is what it is:

- **Nothing it can write runs outside later.** `~/.cargo` is read-only: its `bin/` holds the
  `cargo` and `rustc` launchers, and `registry/src` the crates cargo trusts without re-checking,
  so a writable one would let it plant code that runs the next time anyone uses cargo. It gets a
  private `CARGO_HOME` in its state dir instead, with the crates mounted read-only. The common
  `.git` is read-only too, so it can't plant hooks. Its state dir and worktree are its own to
  rewrite (pi's `models.json` included): never run anything from them outside the sandbox. Mount
  what the task's own tools need on the same rule, and check with `bwrap ... bash -c 'ls -A ~'` what it sees.
- **Everything it wrote runs in the sandbox, including the judging.** Building, testing and timing
  its work runs its code (and a `build.rs` or a `.cargo/config.toml` it added): do that in the
  same sandbox, with `--unshare-net` added, since the judging needs no network.
- **Your git doesn't follow its pointer.** A worktree's `.git` is a plain file it can rewrite to
  point at a git dir of its own, whose config can run commands (`core.fsmonitor`). When the
  harness commits its work, use `git --git-dir=<the real worktree git dir> --work-tree=...`, and
  refuse a worktree whose `.git` changed.
- **It still has the network**, which it needs for the endpoint: the internet, and local services
  too (the LAN, mortimer.lan, anything listening on localhost). Never give it anything it could
  send off. Its key is readable inside (`env`): harmless, it only opens the local endpoint, but
  don't pass a real secret the same way.

Give each task its own git worktree on its own branch (`<topic>/NNN-<slug>`), so every attempt can
be judged, compared and kept, and nothing it does touches the main checkout. Tell it not to commit
or push; the harness commits what it leaves.

## Judge it, don't trust it

The model's summary of its own work is a claim, not a result. A harness decides, after pi has
exited:

- **What it touched**: reject changes outside the files it was given.
- **Correctness**: the project's own oracle (tests; for a "same output" task, a bit-for-bit
  fingerprint against main).
- **The gain**: measured by you, not quoted from its log.
- **Read every win.** An oracle covers its cases, not every input: in Anáhata a passing
  fingerprint hid a change that differs only in the sign of zero.
- **Take a win apart.** Its changes come bundled: one experiment's 22.8 % gain was 117 lines, of
  which six did 12 % and the rest nothing or worse. Apply its parts one at a time and judge each.
  Better: ask it to commit each step it keeps, so the harness can judge them commit by commit.
- **Run a setting more than once.** It samples at temperature 1.0: one run per effort level said
  little (medium 5 %, high 23 %, max 8 % on the same task).

It is strongest at the open-ended search (trying ideas, measuring, reverting) and weakest at
keeping code clean: it duplicates rules and leaves large diffs. Ask for the smallest change, forbid
duplicated rules, and expect to rewrite what you keep.

## Benchmarks and the GPU

- **Time nothing while it generates.** It keeps one CPU core busy (unpinned) while it works, at
  0 % when idle. Run in strict phases: the model works, pi exits, then you build and time (pinned
  with `taskset`, interleaved A/B, separate target dirs).
- **RAM.** llama-server's prompt cache grows to about 11 GB at long contexts (it evicts, so it is
  capped). With 28 GB, a big build at the same time can swap: keep `CARGO_BUILD_JOBS` modest.
- **GPU tests fail while it is loaded.** It fills ~23.5 of the 3090's 24 GB, and wgpu prefers the
  discrete GPU, so egui_kittest snapshots (and any check or pre-push hook that runs them) fail with
  `RequestDeviceError ... Device(Lost)`. Run them on the Ryzen's iGPU:
  `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json`, also on `git push`. The desktop
  itself renders on the iGPU already.
- **Log the machine for the whole run,** next to pi's log: GPU temperature, power, memory and load,
  CPU temperature, RAM and swap. Nothing was logged in the first runs. For example:
  `nvidia-smi --query-gpu=timestamp,temperature.gpu,power.draw,memory.used,utilization.gpu
  --format=csv -l 10 > gpu.csv &`, `vmstat -t 10 > vmstat.log &` and
  `while sleep 10; do date +%T; sensors | grep -E 'Tctl|edge'; done > cpu-temp.log &`; stop them
  when pi exits.
- It runs the card at its 350 W limit while it writes: 70 °C at most, and the PSU (Seasonic
  GM-650) held, in a 10-minute test. Hours-long runs haven't been measured.

## Counting tokens

To show whether it saved Claude tokens, count both sides. The local model's usage is in pi's log:
each `message_end` event of an assistant message has `usage` (`input`, `cacheRead`, `output`). pi
resends the whole conversation each turn, so input runs to millions per hour; it costs nothing but
power. Claude's is in its transcript (`~/.claude/projects/<project>/<session>.jsonl`, subagents in
`<session>/subagents/`): each assistant reply's `usage`, counted once per message id (a reply's
usage repeats for each content block). Split Claude's count at the moment the setup ended: building
the harness is paid once, running it is the cost that recurs. On a long run, Claude's biggest cost
is re-reading its own long conversation (cache reads), not writing.
