# Repository Guidelines

## Core Philosophy
- Optimize for clarity, locality, and long-term maintainability.
- Prefer simple, explicit solutions over clever or overly flexible ones.
- Code should read well for a first-time contributor; the shell/runtime is secondary.

## Engineering Practices
- Before writing or changing code, read and follow [prompt-seed.md](prompt-seed.md); it holds the engineering practices for all code in this repo.

## Why This Repo Exists
Why: The purpose of my setup is to reinforce my pursuit of personal excellence in professional software development.

## Philosophy & Guiding Principles
This setup is a deliberate professional workspace for focus and personal excellence. Everything is intentional: every tool exists for a reason, every screen element earns its place, and anything that distracts or dilutes the work is removed. The environment is built for single-tasking, with one monitor, keyboard-first navigation, and one workspace per task so attention stays on the work. I prefer hard-mode learning because mastery matters more than convenience, and a bespoke Neovim workflow forces me to understand my tools deeply. The system is designed so everything has a hotkey and a clear purpose, reinforcing discipline, flow, and craftsmanship.

## Project Structure & Module Organization
- Reference docs and setup notes are in `README.md`
- Two Omarchy machines share these dotfiles: the laptop `resurrection` (Dell XPS 15 9520) and the desktop `stue-pc`. Where they must differ, branch on the hostname in the file that owns the setting (see `omarchy/.config/hypr/autostart.lua`).
- `packages.txt` lists packages the configs need beyond a fresh Omarchy install; add to it whenever a config starts depending on a new package.

## Build, Test, and Development Commands
- `stow -t "$HOME" omarchy` — symlink the Omarchy config into `$HOME`.
- `./check` — the tests: the personal-repos and tidsbanken-mirror sync scripts', the peripheral battery warning's, and the Claude and Codex Neovim plugins'. Run it before pushing. mortimer-ci runs it on every push (`.ci/Containerfile`); see the `mortimer-ci` skill.

## Coding Style & Naming Conventions
- Match the surrounding file style; this repo mixes Lua, shell, and TS.
- Prefer clear, explicit names over comments; only comment when the “why” is not obvious.

## Refactoring & Abstractions
- Follow the Rule of Three: refactor only after duplication appears in three places.
- Avoid introducing helpers or abstractions without a concrete, current need.
- Keep related config and scripts close together to preserve locality.

## Commit & Pull Request Guidelines
- Recent commits use short, capitalized messages (e.g., “Fix …”, “Updated …”); occasional `wip` appears—avoid it for final changes.
- PRs should explain intent, list affected configs, and note any manual verification (e.g., “verified in AwesomeWM”).
- Include screenshots or recordings for UI/WM changes when practical.

## Security & Configuration Notes
- Avoid committing secrets or machine-specific credentials.
- If sensitive data is needed, place it under `encrypted/` and document how it is provisioned.
- Install packages from Arch's official repositories, which are signed and built by trusted packagers. The AUR is not vetted: its build script runs as the user, its install hook runs as root, anyone can adopt an orphaned package, and malware has been found there (a remote-access trojan in July 2025). Never install from the AUR, recommend it, or add it to the setup without raising the risk and asking first, even when a skill such as Omarchy's suggests it. When it is the only source, read the PKGBUILD and install file, and prefer a user-level install pinned to a version (`uv tool install name==x.y`) over anything that runs as root. The same goes for other unvetted sources, such as `curl | sh`.
