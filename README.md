# ToDo Kanban

## Why
Why: The purpose of my setup is to reinforce my pursuit of personal excellence in professional software development.

## Philosophy & Guiding Principles
This setup is a deliberate professional workspace for focus and personal excellence. Everything is intentional: every tool exists for a reason, every screen element earns its place, and anything that distracts or dilutes the work is removed. The environment is built for single-tasking, with one monitor, keyboard-first navigation, and one workspace per task so attention stays on the work. I prefer hard-mode learning because mastery matters more than convenience, and a bespoke Neovim workflow forces me to understand my tools deeply. The system is designed so everything has a hotkey and a clear purpose, reinforcing discipline, flow, and craftsmanship.

Docs: [Codex in Neovim](omarchy/.config/nvim/lua/custom/codex/README.md)


| Backlog                   | Preperation | Wip | Final inspection | Done                           |
| ------------------------- | ----------- | --- | ---------------- | ------------------------------ |
| Tesing                    |             |     |                  | Spellchecking                  |
| Breakpoints               |             |     |                  | Relative line numbers          |
| Telescope resume          |             |     |                  | Telerscope ignore node_modules |
| Install Neotest           |             |     |                  | Tmux                           |
| |             |     |                  | Harpoon                        |
| |             |     |                  | Copilot                        |
| Show Package size         |             |     |                  | Autosave                       |
| Show types, uses etc      |             |     |                  | Printable Keyboard shortcuts   |
| Add telescope help text   |             |     |                  | Autoformatting                 |
| |             |     |                  | 80 line ruler                  |
|  |             |     |                  | Center window                  |
| |             |     |                  | Pretier                        |
| telekasten.nvim           |             |     |                  | Typescript                     |
| Obsidian note integration |             |     |                  | Linter                         |
| |             |     |                  | Kanban                         |
| |             |     |                  | Prettier                       |
|                           |             |     |                  | Prettier add html, css, yaml   |
|                           |             |     |                  | Zoom in and out                |
|                           |             |     |                  | VimBeGood                      |
|                           |             |     |                  | Telescope show hidden          |
|                           |             |     |                  | Workspace shotcuts             |
|                           |             |     |                  | Tmux styling                   |
|                           |             |     |                  | Neotree file manager           |
|                           |             |     |                  | Fix, hidden files              |
|                           |             |     |                  | Rename Repo                    |
|                           |             |     |                  | Lsp next error                 |
|                           |             |     |                  | Upgrade harpoon                |
|                           |             |     |                  | Illuminate                     |
|                           |             |     |                  | Lsp Docs                       |
|                           |             |     |                  | Fix, Alacrity scroll           |
|                           |             |     |                  | Buffer navigaton keys          |
|                           |             |     |                  | Find Better Theme              |
|                           |             |     |                  | Nerd Font                      |
|                           |             |     |                  | Markdown preview               |
|                           |             |     |                  | Add dependencies reademe       |
|                           |             |     |                  | LasyGit                   |
|                           |             |     |                  | find new wallpaper       |
|                           |             |                 |     |  TTS better voice  |
|                           |             |     |                  | Multi clipboard          |
| | | | | Fix, Harpoon autosave     |
| | | | | Emojis                   | 


https://github.com/mg979/vim-visual-multi


## Bootstrap dotfiles

A pull can add files that the machine has not linked yet, such as a new Claude
skill. After pulling, restow every package the machine uses and install any new
packages:

```bash
stow -R -t "$HOME" omarchy claude codex  # wsl instead of omarchy under WSL
grep -v '^#' packages.txt | sudo pacman -S --needed -
```

### Omarchy

Install the packages the configs need, then link them into `$HOME`. Move any
file stow reports as a conflict (Omarchy's fresh-install defaults) out of the
way first.

```bash
grep -v '^#' packages.txt | sudo pacman -S --needed -
mkdir -p ~/.local/state/mpd  # mpd's log and database; gitignored, so not in the clone
stow -t "$HOME" omarchy
```

Omarchy saves `~/.config/omarchy/shell.json` by writing a new file over the
link, both when the bar is changed and in update migrations, so stow later
reports it as a conflict. Take the live file into the repo, relink it, and
review what changed:

```bash
stow --adopt -t "$HOME" omarchy
git diff
```

On the Dell XPS 15 9520 also install `nvidia-container-toolkit` for the GPU
Kokoro image.

On the desktop (`stue-pc`) mount the second NVMe drive, labelled `extraDisk`,
which holds the music library and the Steam library:

```bash
sudo mkdir -p /mnt/extraDisk
echo 'UUID=aff989d4-e805-4c97-bd31-0bc5b78d3526  /mnt/extraDisk  ext4  defaults,noatime,nofail  0 2' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload && sudo mount /mnt/extraDisk
rmdir ~/Music && ln -s /mnt/extraDisk/Music ~/Music
```

The Mandelbrot wallpaper takes hours of CPU, so it renders only on request,
and the laptop renders it on the desktop over SSH (see
`omarchy/.config/omarchy/hooks/theme-set.d/live-wallpapers`). On the desktop,
start sshd and let the home network through Omarchy's firewall:

```bash
sudo systemctl enable --now sshd
sudo ufw allow from 192.168.86.0/24 to any port 22 proto tcp comment 'ssh from LAN'
```

On the laptop, install its key on the desktop and trust the desktop's key
under the router's name for it, `stue-pc.lan`. The script looks the address up
again on every connection, since it can change:

```bash
ssh-copy-id cinmay@stue-pc.lan
ssh -o HostKeyAlias=stue-pc.lan "cinmay@$(getent ahostsv4 stue-pc.lan | awk 'NR == 1 { print $1 }')" true
```

In Steam, add `/mnt/extraDisk/SteamLibrary` under Settings → Storage.

The low battery warning for mice and keyboards
(`omarchy/.config/peripheral-battery/check.sh`, every 30 minutes) reads
Bluetooth devices on both machines by itself. The SteelSeries Aerox 3 on its
2.4 GHz dongle needs `rivalcfg`, which is only on PyPI and in the AUR. Install
it as your user, pinned to a version, so no unreviewed code runs as root and
nothing changes until you pick a new version. Then let the logged-in user open
the dongle with a one-line rule. rivalcfg reaches the dongle through libusb, so
the rule is for the USB device, and its number must sort before
`73-seat-late.rules`, which applies `uaccess`. rivalcfg still warns that its
own udev rules are missing; that is expected.

```bash
uv tool install rivalcfg==4.17.0
echo 'SUBSYSTEM=="usb", ATTRS{idVendor}=="1038", ATTRS{idProduct}=="1838", TAG+="uaccess"' \
  | sudo tee /etc/udev/rules.d/70-steelseries-aerox3.rules
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=usb --attr-match=idVendor=1038
rivalcfg --battery-level  # Discharging [========= ] 95 %
```

Plug the TV into the motherboard's HDMI port, not the RTX 3090's. The desktop
then runs on the Ryzen's built-in GPU (`omarchy/.config/uwsm/env-hyprland.d/primary-gpu`)
and local models and games get all 24 GB of the RTX 3090. A game picks the
built-in GPU unless told otherwise, so give each game this launch option in
Steam (Properties → General → Launch Options):

```
SDL_VIDEO_DRIVER=x11 __NV_PRIME_RENDER_OFFLOAD=1 __VK_LAYER_NV_optimus=NVIDIA_only __GLX_VENDOR_LIBRARY_NAME=nvidia %command%
```

`SDL_VIDEO_DRIVER=x11` sends the game window through Xwayland. On native
Wayland the old GTX 1060 (driver 580) could not hand its frames to a compositor
on the AMD GPU: BeamNG.drive failed with "Vulkan failed to create swapchain".
Not yet retried with the RTX 3090 on the current driver.

Omarchy chooses the NVIDIA driver only at install, so after swapping the card
check that the RTX 3090 runs the current open driver (`linux-omarchy-nvidia-open`
and `nvidia-utils`), not the 580xx legacy driver the GTX 1060 needed
([omarchy#23619](https://github.com/omacom/omarchy/issues/23619)).

The local model for agents is Qwen 4 (Qwen4-35B-A3B), chosen over Omarchy's
Inkling 2 Mini on 2026-12-21 because it is faster and at least as good; how
agents use it, and what it is and isn't for, is in the `local-model` skill.
Omarchy's catalogue has no Qwen 4, so it runs in our own llama.cpp build as the
user unit `qwen4-local` (`omarchy/.config/systemd/user/`), not enabled, on the
port and key of Omarchy's Inkling recipe. Set Inkling up first, since that
creates the key, then stop it: the two must never run together.

```bash
omarchy models use inkling-2-mini-llamacpp-cuda && omarchy models stop
sudo pacman -S --needed cuda
git clone https://github.com/ggml-org/llama.cpp ~/src/llama.cpp
cd ~/src/llama.cpp && git checkout d6b5810cc   # b13579, the build Qwen 4 was measured on
cmake -B build -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=86 -DCMAKE_BUILD_TYPE=Release
cmake --build build -j --target llama-server
```

Download the two `UD-IQ4_XS` files of `unsloth/Qwen4-35B-A3B-GGUF` (revision
`3260a77d6f04ad2a5b227b1915b6a1d148140fad`, 30 GB) into
`~/models/qwen4-35b-a3b/UD-IQ4_XS/`, check them against the sha256 sums Hugging
Face lists. `systemctl --user start qwen4-local` loads it in about 5 s; it fills
about 23 GB of the card and serves an OpenAI-compatible endpoint on
`http://127.0.0.1:11435/v1`. It runs only while a job needs it: start it and
`systemctl --user stop` it deliberately, which also drops its weights from RAM.

#### REAPER

REAPER lives in `~/opt/REAPER`, installed from Cockos's tarball rather than
Arch's `reaper` package, which trails the latest release. To install or
update, take the newest `reaperNNN_linux_x86_64.tar.xz` from
<https://www.reaper.fm/download.php> and run its installer; settings in
`~/.config/REAPER` are kept:

```bash
tar -xf reaper*_linux_x86_64.tar.xz
sh reaper_linux_x86_64/install-reaper.sh --install ~/opt --integrate-user-desktop
```

REAPER runs under XWayland, and Omarchy sets `force_zero_scaling`, so on the
laptop's 2x display the UI is tiny. Under `[.swell]` in
`~/.config/REAPER/reaper.ini` set `ui_scale=2.0`. That file is per machine,
so the desktop keeps its own scale.

### WSL

```bash
stow -t "$HOME" wsl
```

`~/tidsbanken-mirror` is the agents' read-only copy of every Tidsbanken repository, active ones in `repos/` and archived ones in `_Archived/`, for searching code across repositories. `.claude/rules/tidsbanken-mirror.md` tells Claude Code about it in every project, and the `tidsbanken-mirror` skill holds `sync.sh`, which builds the whole mirror on a new machine and keeps it up to date: `~/.claude/skills/tidsbanken-mirror/sync.sh` (a first run clones about 400 repositories). Create `~/.claude` before stowing, as for the Claude Code package below.

#### Tidsbanken Claude plugin

The `tb` plugin (Tidsbanken's skills) comes from the Claude organization: it is synced from claude.ai to every member's Claude Code, so nothing is installed here. `claude plugin list` shows it as `tb@synced`. Clone `Tidsbanken/tb-home` to contribute to it.

Do not install the old `tb@tidsbanken` from `tidsbanken/agent-plugins`: an installed `tb` hides the synced one. Claude Code on Windows has its own `%USERPROFILE%\.claude\settings.json`, outside the dotfiles; remove any `tidsbanken` marketplace and `tb@tidsbanken` entry there.

#### .NET

Tidsbanken projects target .NET 8 and .NET 10; Ubuntu ships both SDKs, so apt keeps them updated:

```bash
sudo apt install dotnet-sdk-8.0 dotnet-sdk-10.0
```

The internal packages (`Tidsbanken.Core.Api` and others) come from GitHub Packages. Restore needs a token with `read:packages`, stored in the user-level `~/.nuget/NuGet/NuGet.Config`, outside the dotfiles:

```bash
gh auth refresh -s read:packages
dotnet nuget add source https://nuget.pkg.github.com/Tidsbanken/index.json \
  -n Tidsbanken -u "$(gh api user -q .login)" -p "$(gh auth token)" --store-password-in-clear-text
```

Neovim uses roslyn.nvim for C#. Mason's copy of the server is too old for the plugin, so install it as a .NET tool from Microsoft's feed (`.zshrc` puts `~/.dotnet/tools` on PATH). Run the same command with `update` instead of `install` to upgrade it:

```bash
dotnet tool install -g roslyn-language-server --prerelease \
  --source https://pkgs.dev.azure.com/azure-public/vside/_packaging/vs-impl/nuget/v3/index.json
```

### Claude Code (all machines)

```bash
mkdir -p ~/.claude  # without it stow links the whole directory, pulling credentials and history into the repo
stow -t "$HOME" claude
```

The package holds `settings.json` and `CLAUDE.md`. `CLAUDE.md` is a link to [prompt-seed.md](prompt-seed.md), so Claude follows the same engineering practices in every project on the machine. A project opts out by saying so in its own `AGENTS.md`.

`skills/kickoff` is the `/kickoff` skill: how a project is started or picked up again (start with why, a design journal, a spike, a retrospective, a lean `AGENTS.md`).

`skills/personal-repos` keeps `~/personal`, a clone of every active `cinmay` and `Regncon` repository for agents to work in. Set it up by asking Claude for the personal repos, or run `~/.claude/skills/personal-repos/sync.sh`. It needs `gh` logged in as `cinmay` and SSH to GitHub as `cinmay`, so it is not set up on the work PC.

### Codex (all machines)

```bash
mkdir -p ~/.codex  # without it stow links the whole directory, pulling credentials and sessions into the repo
stow -t "$HOME" codex
```

The package holds only `AGENTS.md`, the same link to [prompt-seed.md](prompt-seed.md), so Codex follows the same practices as Claude.

#### ChatGPT blank window with `[WARN:COPY MODE]`

This title comes from WSLg. Check its Windows display connection:

```bash
rg 'rdp_allocate_shared_memory|use_gfxredir' /mnt/wslg/weston.log
```

A shared-memory `Input/output error` followed by `use_gfxredir = 0` matches
[this WSL bug](https://github.com/microsoft/openvmm/issues/4274). Changing
ChatGPT's Wayland/X11 flags does not repair that connection; even an internal
app screenshot can look normal while the Windows window stays blank.

Save work and stop background jobs first: the following command terminates
**all WSL distributions**, including tmux sessions. Run it in **Windows PowerShell**:

```powershell
wsl --shutdown
```

Reopen Ubuntu, run `chatgpt`, and check that the new Weston log reports
`use_gfxredir = 1`. Restarting just ChatGPT or terminating only Ubuntu may not
clear the faulty VM state.

As of 2026-09-11, the [upstream fix](https://github.com/microsoft/WSL/pull/41499)
is included in [WSL 2.9.10 preview](https://github.com/microsoft/WSL/releases/tag/2.9.10),
but stable 2.7.13 still uses the older DeviceHost component. Installing the
preview is a separate choice; `wsl --update --pre-release` opts into that channel.

## Install Neovim

https://github.com/neovim/neovim/wiki/Installing-Neovim#install-from-source

### Checkout spesific version

```bash
git tag
git checkout v0.10.4
```

### Prerequisites

https://github.com/neovim/neovim/blob/master/BUILD.md#build-prerequisites
Node ( required for some plugins )

Install node

```bash
https://github.com/nvm-sh/nvm?tab=readme-ov-file#installing-and-updating
```

### Build and install

```bash
rm -r build/  # clear the CMake cache
make CMAKE_EXTRA_FLAGS="-DCMAKE_INSTALL_PREFIX=$HOME/neovim" CMAKE_BUILD_TYPE=Release -j 16
make install
export PATH="$HOME/neovim/bin:$PATH" # add to .bashrc
```

## Install Typescript

run :Mason
Use ctrl + f to search for the language you want to install

## Find keybindings

run :Verbose map <the keybinding> e.g. :Verbose map <leader>g

## Local Neovim Text To Speech

Dependencies on Arch:

```bash
sudo pacman -S mpv socat mpc
```

Kokoro-FastAPI starts at login from the Podman quadlet in
`omarchy/.config/containers/systemd/`. Every machine runs the CPU image: playback
streams as the audio is generated, so the GPU image no longer starts noticeably
faster, and on the XPS it kept the NVIDIA GPU awake and the fans spinning.

```bash
systemctl --user daemon-reload
systemctl --user start kokoro-tts-cpu
```

Start Kokoro-FastAPI manually with Podman:

```bash
podman run --rm \
  --name kokoro-tts \
  -p 127.0.0.1:8880:8880 \
  -e HOST=0.0.0.0 \
  -e PORT=8880 \
  ghcr.io/remsky/kokoro-fastapi-cpu:latest
```

Test the TTS endpoint manually:

```bash
curl -s http://127.0.0.1:8880/v1/audio/speech \
  -H "Content-Type: application/json" \
  -d '{
    "model": "kokoro",
    "voice": "af_heart",
    "input": "Hello from local text to speech in Neovim.",
    "response_format": "mp3"
  }' \
  --output /tmp/test-tts.mp3

mpv /tmp/test-tts.mp3
```

Neovim usage examples:

```text
gsiw        speak inner word
gsap        speak paragraph
gss         speak current line
3gss        speak 3 lines
visual gs   speak selection
<leader>rp  pause/resume
```

Playback volume is configured in `require("local_tts").setup()` with `volume`
and `volume_max`.

Starting TTS pauses MPD playback without resuming it afterward. The hardware
Play/Pause media keys toggle active TTS playback first, then fall back to the
normal Omarchy/playerctl media behavior when TTS is not running.

## Rider keybindings


Link to plugins: https://github.com/JetBrains/ideavim/wiki/IdeaVim-Plugins
Link to commands https://github.com/JetBrains/ideavim/blob/master/src/main/java/com/maddyhome/idea/vim/package-info.java
