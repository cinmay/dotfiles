---
name: local-model
description: Hand work to the local model on stue-pc (Qwen 4 on the RTX 3090, through pi) and judge what it returns. Use when the user asks to use the local model, to run a long or open-ended task on it (optimising, exploring, summarising, triage) instead of on Claude, when a pi run hangs, comes back empty or errors on its thinking level, when GPU tests fail on stue-pc while the model is loaded, or when the user asks which local model to run or whether to chat with one.
---

# local-model

stue-pc's RTX 3090 runs a local model for agents: **Qwen 4** (Qwen4-35B-A3B, a mixture of experts
with 3B active, unsloth's UD-IQ4_XS GGUF) in our own llama.cpp build. It costs electricity, not
tokens, and can run for hours. Setting it up is in the dotfiles README (stue-pc); this skill is how
to work with it. Claude Code can't drive it (its subagents run only Claude models): **`pi`**, called
from Bash, is the way in.

## What it is for, and what it isn't

The experiments are done (2026-12-18 to 2026-12-22). What they settled:

- **For:** long, unattended jobs that a judge which isn't the model decides: tests, a benchmark, a
  diff Claude reads. Its first real run (2026-12-22, high effort) finished an Anáhata speed-up in a
  sandbox on its own: 31 minutes, 99 turns, every check passed, and it became Anáhata PR #118.
  Also fine for summarising, triage and exploring a repository.
- **Not for precise work or conversation.** Every local model tried gets details wrong and claims
  otherwise (all three believed `Iterator::sum` starts at 0.0; it starts at -0.0), and writes code
  that has to be rewritten. The user decided (2026-12-22) against a Neovim chat client for it, like
  `custom/claude` and `custom/codex`: an editor chat is precise work, and it isn't worth a third
  client. For a casual chat, `pi` in a terminal is enough.
- **Games through an MCP server** (playing for fun without spending Claude tokens) are a fair use,
  not yet tried: `pi mcp add <name> -- <command>`. A game on stue-pc's GPU competes with the model
  for VRAM (below). The Sims 4 project (`~/Documents/sims4`) uses its own bridge, not MCP, and its
  work (placements, mods) is precise: keep that on Claude.

Why Qwen 4 (`RESULTS.md` in the `moe-test` repository, 2026-12-21): three models on the same coding
tasks. It was the fastest by far, and as good as the others at moderate effort.

| Model | Writing | Reading | Notes |
| --- | --- | --- | --- |
| Qwen4-35B-A3B UD-IQ4_XS | 126–134 tok/s | 3,900 tok/s | chosen; IQ3_XXS no faster in llama.cpp |
| Inkling 2 Mini (Omarchy's recipe) | 89–95 tok/s | 2,100 tok/s | the first model, the 2026-12-18 spike |
| Muse Glimmer 1.5 30B (dense) | 47–48 tok/s | 1,500 tok/s | found the single best idea, 2.7× slower |
| DeepSeek V4 Flash UD-Q2_K_XL | 6–9 tok/s | 260 tok/s | experts read from the SSD; not worth it |

The field moves fast and the user wants to hear about new local models: when one would fit 24 GB
and beat Qwen 4, say so. Check `omarchy models list` too: once Omarchy's catalogue has a model that
good, its container (no network, read-only, no capabilities) is safer than our hand-run server.

## Before a long run: discuss it first

The first run with a local model (the Anáhata optimiser spike, 2026-12-18) taught the most where it
was least prepared. Before anything runs unattended, discuss it with the user (for a spike, the
kickoff skill's way of starting): the question it answers, what is measured and how runs are
compared (more than one per setting), the judge, the sandbox (reviewed by an independent agent
before the first run: it is security), and what Claude reads afterwards (verdicts and winning
diffs, from a script, so Claude's cost doesn't grow with a long conversation). The 2026-12-22 real
run is a worked example: its plan, sandbox and acceptance script are in `real-run/` of the
`moe-test` repository (`git@mortimer.lan:repos/moe-test.git`, cloned at `~/src/moe-test` on stue-pc).

Still unmeasured, in the user's words "every cycle counts": whether the project's engineering
practices (AGENTS.md: KISS, YAGNI, no duplicated rules, the smallest change) in the brief make its
changes smaller and cleaner for the same gain.

## Start it, use it, stop it

Starting and stopping it are both **deliberate** (the user, 2026-12-22). Nothing starts it on its
own (the unit isn't enabled) and nothing stops it on its own. Start it when a job needs it and stop
it when the job is done, and tell the user each time. Between jobs, none of it stays in memory: a
running server holds the whole 3090, about 19 GB of RAM for its weights and more for its prompt
cache, and stopping drops the weights from the page cache too (the unit's `ExecStopPost`). Starting
is cheap: 5.4 s from disk to answering. Never stop a server you didn't start, or one in use: check
`/slots` first.

```sh
systemctl --user status qwen4-local           # not enabled: it never starts on its own
systemctl --user start qwen4-local            # ready when /health answers 200
systemctl --user stop qwen4-local             # frees the VRAM, its RAM, and its weights' page cache
journalctl --user -u qwen4-local -n 50
curl -s -H "Authorization: Bearer $(cat ~/.config/omarchy/agent-local/key)" \
  http://127.0.0.1:11435/slots                # is_processing: is someone using it now?
```

The unit is `omarchy/.config/systemd/user/qwen4-local.service` in the dotfiles. The endpoint is
`http://127.0.0.1:11435/v1` (OpenAI-compatible; the model id is `qwen4-35b-a3b`; a Bearer key in
`~/.config/omarchy/agent-local/key`). It has **one slot**: requests queue, so one agent loop at a
time, and a second loop silently waits behind the first (check `/slots` before starting a long
run).

It borrows the port and key of Omarchy's Inkling 2 Mini recipe, so pi reaches either the same way.
**Never run both**: `omarchy models start` with `qwen4-local` up fails on the port. Omarchy's
Inkling is still set up (`omarchy models status`); never edit its Quadlet units under
`~/.config/containers/systemd/omarchy-agent-local*`, `omarchy models` writes them.

If a CUDA program crashes on load with "no kernel image is available for execution on the device",
the NVIDIA driver is the 580xx legacy one (`pacman -Q | grep nvidia`); it needs
`linux-omarchy-nvidia-open` and `nvidia-utils` (omacom/omarchy#23619, and the README's stue-pc
section).

### From the laptop

Omarchy shares a model between machines over Tailscale (`omarchy models share` and `pair`), only
for models it runs itself, and the user won't install Tailscale. Use an SSH tunnel from the laptop
instead (not tried yet): `ssh -N -L 11435:127.0.0.1:11435 cinmay@stue-pc.lan`. pi on the laptop then
works as below; the key file has to be copied over by the user.

## Calling it through pi

Use a throwaway agent dir, so the user's own pi settings (and Omarchy's generated pi extension,
`~/.pi/agent/extensions/omarchy-local.ts`, which knows only Omarchy's own models) stay out:

```sh
state=$(mktemp -d)              # this run's own dir: pi's config here, its cargo home below
agent=$state/pi-agent; mkdir -p "$agent"
cp ~/.claude/skills/local-model/qwen4-models.json "$agent/models.json"
echo '{"quietStartup": true, "compaction": {"reserveTokens": 40000}}' > "$agent/settings.json"
export LOCAL_MODEL_KEY=$(cat ~/.config/omarchy/agent-local/key)   # pi reads "$NAME" from the env

pi --agent-dir "$agent" --no-session --no-mcp --no-context-files --no-extensions --no-skills \
   --no-prompt-templates --tools read,bash,edit,write \
   --model local/qwen4-35b-a3b --thinking high \
   --mode json -p "$brief" < /dev/null > pi.jsonl
```

Each line there is there for a reason that cost someone a run:

- **`< /dev/null`.** `pi -p` waits for stdin when it isn't a terminal: without it, the run hangs
  until its timeout without sending anything.
- **The thinking levels (`qwen4-models.json`).** Qwen 4's chat template accepts
  `reasoning_effort` off, low, high and xhigh, and raises an error on anything else, "medium"
  included. llama-server turns thinking on by default, and the template refuses thinking on with
  effort off. So each pi level sends the template's own values in `chat_template_kwargs`, pi's
  top-level `reasoning_effort` is off (`supportsReasoningEffort: false`), and minimal, medium and
  max are hidden. pi's default level is medium: always pass `--thinking`. Low and high gave
  correct answers; xhigh gave a wrong one. Pick a level on purpose and keep it fixed across runs
  you compare. (Inkling, for comparison, ignores `enable_thinking` and takes `reasoning_effort`.)
- **`maxTokens` 32768.** The reasoning and the answer share it, and these models think a lot: at
  4K, two answers came back empty.
- **The compaction reserve.** pi compacts when the context passes the window minus the reserve
  (16K by default), but a turn can then still ask for 32K of output and overflow the slot. 40K
  keeps room. Compaction works in `-p --no-session` mode, the summary written by the same model;
  the real run compacted once, at about 123K.
- **`--no-context-files`.** pi otherwise loads the repository's AGENTS.md and CLAUDE.md, written
  for Claude: give it a brief of its own, short and specific.
- **`--mode json`.** The whole trace, one event per line: what it ran, what it saw, and its usage.
  Plain text mode prints only the final answer.

An hour's run is about 200 replies (the real run: 99 turns in 31 minutes).

## Sandbox it

With `bash` and `edit` it can do anything you can. Run it in `bwrap` as an **allowlist**: the
system read-only, the home folder an empty tmpfs, and only what it needs mounted back. Hiding known
secrets one by one always misses one: this machine has the Claude login, Codex's, Omarchy's agent
sign-ins and a browser profile in the home folder. `/run` (session sockets, the user's bus) is
hidden, the environment cleared, and it gets **no network**: a Unix socket is its one way out, to
the model's port. This is the real run's sandbox (`real-run/sandbox` in `moe-test`):

```sh
# Outside: bridge a socket in the state dir to the model's port.
socat UNIX-LISTEN:"$state/llm.sock",fork,mode=600 TCP:127.0.0.1:11435 &
# Inside: the same port on the sandbox's own loopback, forwarded to that socket.
inner='socat TCP-LISTEN:11435,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:"$STATE/llm.sock" &
for _ in $(seq 50); do (exec 3<>/dev/tcp/127.0.0.1/11435) 2>/dev/null && break; sleep 0.1; done
exec "$@"'
mkdir -p "$state/cargo-home/registry"
bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --tmpfs /run --tmpfs "$HOME" \
  --ro-bind "$HOME/.rustup" "$HOME/.rustup" --ro-bind "$HOME/.cargo" "$HOME/.cargo" \
  --bind "$state" "$state" --ro-bind "$HOME/.cargo/registry" "$state/cargo-home/registry" \
  --bind "$checkout" "$checkout" --tmpfs /mnt --tmpfs /var/log \
  --unshare-net --unshare-pid --unshare-ipc --die-with-parent --chdir "$checkout" --clearenv \
  --setenv HOME "$HOME" --setenv PATH "$PATH" --setenv TERM dumb --setenv STATE "$state" \
  --setenv CARGO_HOME "$state/cargo-home" --setenv CARGO_NET_OFFLINE true \
  --setenv LOCAL_MODEL_KEY "$LOCAL_MODEL_KEY" \
  bash -c "$inner" sandbox pi --agent-dir "$agent" ...
```

Why each mount is what it is:

- **Nothing it can write runs outside later.** `~/.cargo` is read-only: its `bin/` holds the
  `cargo` and `rustc` launchers, and `registry/src` the crates cargo trusts without re-checking,
  so a writable one would let it plant code that runs the next time anyone uses cargo. It gets a
  private `CARGO_HOME` in its state dir instead, with the crates mounted read-only. Its state dir
  and checkout are its own to rewrite (pi's `models.json` included): never run anything from them
  outside the sandbox. Mount what the task's own tools need on the same rule, and check with
  `bwrap ... bash -c 'ls -A ~'` what it sees.
- **A clone of its own, not a worktree.** The checkout is a fresh clone with its `.git` inside, so
  it can commit each step it keeps and nothing of the user's repository is mounted. A worktree's
  `.git` is a plain file it could point at a git dir of its own, whose config can run commands
  (`core.fsmonitor`): fetch its commits from the clone into the real repository, never run git in
  the clone outside the sandbox.
- **Everything it wrote runs in the sandbox, including the judging.** Building, testing and timing
  its work runs its code (and a `build.rs` or a `.cargo/config.toml` it added).
- **No network, one socket.** It reaches the model and nothing else: not the internet, the LAN,
  mortimer.lan or anything else listening on localhost. `/mnt` (the user's other disk) and
  `/var/log` (the journal, which the user's group can read) are hidden too. Its key is readable
  inside (`env`): harmless, it only opens the model, but don't pass a real secret the same way.
- **Limits are the caller's.** Run the whole run in a systemd unit with `MemoryMax` and
  `TasksMax`, and a time ceiling (`timeout`).

Give each attempt its own clone and branch (`<topic>/NNN-<slug>`), so every attempt can be judged,
compared and kept.

## Judge it, don't trust it

The model's summary of its own work is a claim, not a result. A harness decides, after pi has
exited:

- **What it touched**: reject changes outside the files it was given.
- **Correctness**: the project's own oracle (tests; for a "same output" task, a bit-for-bit
  fingerprint against main). Of five Qwen 4 optimisation answers, two were not bit-identical and
  one failed its own debug asserts.
- **The gain**: measured by you, not quoted from its log.
- **Read every win.** An oracle covers its cases, not every input: in Anáhata a passing
  fingerprint hid a change that differs only in the sign of zero.
- **Take a win apart.** Its changes come bundled: one experiment's 22.8 % gain was 117 lines, of
  which six did 12 % and the rest nothing or worse; Muse's +18.5 % was mostly two inline hints.
  Apply its parts one at a time and judge each. Better: ask it to commit each step it keeps, so the
  harness can judge them commit by commit.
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
- **The 3090 is the model's alone.** It fills ~23.3 of the 24 GB. The desktop renders on the
  Ryzen's iGPU; a game on the 3090 needs the model stopped first. wgpu prefers the discrete GPU,
  so egui_kittest snapshots (and any check or pre-push hook that runs them) fail with
  `RequestDeviceError ... Device(Lost)` or hang: run them on the iGPU with
  `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/radeon_icd.json`, also on `git push`.
- **Log the machine for the whole run,** next to pi's log: GPU temperature, power, memory and load,
  CPU temperature, RAM and swap (`monitor.sh` in `moe-test` does it). For example:
  `nvidia-smi --query-gpu=timestamp,temperature.gpu,power.draw,memory.used,utilization.gpu
  --format=csv -l 10 > gpu.csv &`, `vmstat -t 10 > vmstat.log &` and
  `while sleep 10; do date +%T; sensors | grep -E 'Tctl|edge'; done > cpu-temp.log &`; stop them
  when pi exits.
- It runs the card at its 350 W limit while it writes: 70 °C at most, and the PSU (Seasonic
  GM-650) held, in a 10-minute test.

## Counting tokens

To show whether it saved Claude tokens, count both sides. The local model's usage is in pi's log:
each `message_end` event of an assistant message has `usage` (`input`, `cacheRead`, `output`). pi
resends the whole conversation each turn, so input runs to millions per hour; it costs nothing but
power. Claude's is in its transcript (`~/.claude/projects/<project>/<session>.jsonl`, subagents in
`<session>/subagents/`): each assistant reply's `usage`, counted once per message id (a reply's
usage repeats for each content block). Split Claude's count at the moment the setup ended: building
the harness is paid once, running it is the cost that recurs. On a long run, Claude's biggest cost
is re-reading its own long conversation (cache reads), not writing.
