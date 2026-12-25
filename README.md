# macOS Dev Setup Scripts

A collection of shell scripts to set up and maintain a macOS (Apple Silicon) development machine, targeting a React / Next.js / TypeScript / PostgreSQL / Vercel stack.

## Install on a freshly formatted Mac

One command clones this repo into `~/Documents/scripts`, installs everything and schedules the nightly cleanup:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/mbarradev-debug/macos-dev-setup-scripts/main/setup.sh)"
```

It asks for your administrator password once, at the start, and no yes/no questions. If macOS asks whether the terminal may access Documents, allow it. It never opens a permission screen: at the end it only lists the [optional permissions](#optional-permissions). If your SSH key is not on GitHub yet, it copies the key and opens the page to add it. It is safe to run again: finished steps are skipped.

It does not restore personal data. Back up ROMs, saves, controller settings and documents before formatting.

### Optional permissions

Everything works without them. Turn them on in System Settings > Privacy & Security only if you want what they add.

| App | Permission | What it adds |
| --- | --- | --- |
| Mac Nightly Clean | Full Disk Access | Also cleans the Trash and Downloads every night |
| iTerm2 | Full Disk Access | Commands can read protected folders (Trash, Safari, Mail) |
| iTerm2 | Accessibility | Commands can control windows and the keyboard |
| iTerm2 | App Management | Commands can update or delete installed apps |
| iTerm2 | Developer Tools | Your own unsigned programs run without extra checks |

For guided steps, run `./mac-setup-iterm-permissions.sh` (iTerm2) or `nightly-clean/install.sh --guide` (Mac Nightly Clean).

## Scripts

| Script | Description |
| --- | --- |
| `setup.sh` | Main script: runs all the setup scripts below in order, then installs and schedules the nightly cleanup. |
| `mac-setup-base.sh` | Base macOS setup: Xcode Command Line Tools (+ license), Homebrew, Oh My Zsh, Powerlevel10k, Fira Code Nerd Font, and zsh plugins (`zsh-autosuggestions`, `zsh-syntax-highlighting`). Works with just the Command Line Tools (no Xcode.app needed), and registers the font with macOS right away (fresh macOS 27 installs otherwise ignore new fonts until the next login). |
| `mac-install-cli-tools.sh` | Installs essential CLI tools: Homebrew, Git, GitHub CLI, nvm + Node.js 24, Vercel CLI, PostgreSQL client (`psql`), Neovim, tree, tmux, ripgrep, fzf, bat, eza, jq, htop, direnv, Watchman, uv, xcodegen, glslang, exiftool, imagemagick, mpv, whisper.cpp, macmon, mactop, NestJS CLI, and Claude Code. Also drops minimal config files for Neovim (`~/.config/nvim/init.lua`) and tmux (`~/.tmux.conf`). |
| `mac-setup-lazyvim.sh` | Clones [`lazyvim-config`](https://github.com/mbarradev-debug/lazyvim-config) into `~/.config/nvim` over HTTPS (push stays on SSH), installs the `tree-sitter` CLI, and runs its `install.sh` (Neovim, pinned plugin versions, `snacks_picker`/`snacks_explorer` extras, and the `LazyVim-Atajos.md` keybindings cheat sheet symlinked into `$HOME`). Idempotent; backs up any pre-existing `~/.config/nvim` that isn't already that repo. |
| `mac-install-gui-apps.sh` | Installs GUI applications via Homebrew Cask: editors/IDEs, database/API tools, browsers, communication apps, multimedia/gaming, and utilities. |
| `mac-setup-iterm-permissions.sh` | Gets iTerm2 ready with the privacy permissions a dev terminal needs. Automates what macOS allows (Touch ID for `sudo` via `/etc/pam.d/sudo_local` plus `pam-reattach` for tmux, and the Developer Tools pane via `spctl developer-mode enable-terminal`), then opens Accessibility, App Management, Developer Tools and Full Disk Access one at a time and waits for you to turn iTerm on. Ends with a read-only verification summary; `--check` only verifies and `--auto`, which is what `setup.sh` uses, does only the automatic part. Never edits the TCC database or touches SIP. Runs from any terminal; run `--check` from iTerm2. |
| `mac-setup-ssh-github.sh` | Generates a personal SSH key and configures `~/.ssh/config` for GitHub. |
| `mac-clone-repos.sh` | Clones a predefined set of work repositories into local folders. Requires a `github-work` host alias (with your work key) in `~/.ssh/config`; skips repos already cloned and exits non-zero if any clone fails. |
| `nightly-clean/` | Mac Nightly Clean: the daily cleanup of macOS and the Macade app. See [below](#nightly-cleanup). |
| `mac-clean-zsh-history.sh` | Keeps `~/.zsh_history` small and useful: drops lines with secrets (tokens, passwords, API keys), huge pasted blobs, trivial commands (`ls`, `clear`, `cd ..`), typos (commands that don't exist on your Mac), duplicates (keeps the most recent) and commands unused for a year, while always keeping the rare-but-essential ones (`ssh`, `git clone`, `docker run`...). Backs up before writing, uses zsh's own lock, `--dry-run` and `--restaurar` modes, and `--instalar-zshrc` adds zsh options that stop the history from filling up again. |

## Usage

`setup.sh` runs everything. Each script also works on its own, for example `./mac-install-cli-tools.sh`. See [SETUP.md](SETUP.md) for what each step does.

## Nightly cleanup

Mac Nightly Clean runs every day at 00:00 from `launchd`. If the Mac is asleep, it runs on wake; if it is shut down, that night is skipped. It never uses `sudo`.

| Cleaned | Condition |
| --- | --- |
| Macade logs, caches, crash reports and empty match folders | Macade and its emulators are closed |
| Caches of a fixed list of apps, Homebrew, npm and pnpm | The app is closed |
| Logs of a fixed list of apps, crash reports | Not in use |
| Temporary files | Older than 3 days |
| Trash and Downloads (optional, off by default) | Needs [Full Disk Access](#optional-trash-and-downloads). Keeps open files, downloads in progress, anything from the last 10 minutes, and folders with repos, `node_modules`, `.env`, ROMs, BIOS or saves (Downloads only) |
| Claude Code session history | Claude Code is closed; settings, skills and `memory/` are kept |
| Docker stopped containers and build cache | Older than 7 days, and only if Docker is running |
| Docker images | Dangling only; named images and volumes are never touched |
| Caches, logs and saved state of uninstalled apps | Older than 7 days |

ROMs, BIOS, saves, controller mappings, emulator settings, sessions, personal folders, preferences and credentials are on a protected list that always wins. Files it does not recognize are kept and written to the log. In Downloads, a compressed file (`.zip`, `.7z`, `.rar`, `.tar.gz`...) is deleted only when its name is not a known MAME or FBNeo romset and everything inside is clearly ordinary (documents, images, source code, apps). Any doubt means it is kept and logged. Disc images (`.iso`, `.bin`, `.cue`, `.img`, `.chd`...) and console ROMs in Downloads are always kept, and so is the whole folder that holds them. Installers (`.dmg`, `.pkg`) are deleted.

```bash
nightly-clean/install.sh                     # build if needed, install and schedule
nightly-clean/install.sh --guide             # optional: open the Full Disk Access screen
nightly-clean/install.sh --check-access      # optional: check that permission from launchd
nightly-clean/install.sh --launchd-dry-run   # dry run from launchd, deletes nothing
nightly-clean/test.sh                        # tests with fake files in a temporary folder
~/Applications/Mac\ Nightly\ Clean.app/Contents/MacOS/mac-nightly-clean --dry-run --verbose
```

### Optional: Trash and Downloads

No permission is needed: without Full Disk Access, the cleanup skips Trash and Downloads and cleans everything else. The log shows both as `skipped (optional permission)`, which is not counted as an error.

To clean them too, run `nightly-clean/install.sh --guide` and turn on **Mac Nightly Clean**. They are included from the next run, with nothing else to change.

### Why it is an app and not a script

`launchd` jobs do not inherit the terminal's Full Disk Access, and granting it to `/bin/bash` would give it to every script. Instead, all the logic is compiled into one signed app in `~/Applications`, and only that app can get the permission, if you choose to give it. It never runs files from this repo. If anything modifies the app, its signature no longer matches and macOS drops the permission.

The installer rebuilds it only when its source changes. If you use the optional permission, turn it on again after a rebuild.

The log is `~/Library/Logs/mac-nightly-clean.log`. To stop the job: `launchctl bootout gui/$(id -u)/com.mbarra.mac-nightly-clean`.

## Shell history cleanup (`mac-clean-zsh-history.sh`)

Run it whenever the history feels noisy, and install the zsh options once so it stays clean on its own:

```bash
./mac-clean-zsh-history.sh --dry-run          # see what would be removed, per rule
./mac-clean-zsh-history.sh                    # clean it (backup in ~/.local/share/zsh-history-backups)
./mac-clean-zsh-history.sh --instalar-zshrc   # one-time: prevent noise from coming back
./mac-clean-zsh-history.sh --restaurar        # undo: restore the latest backup
```

Rules run in this order: secrets → too long → trivial → typos → duplicates → unused for `DIAS_SIN_USO` days → `MAX_ENTRADAS` cap. Anything matching `PATRONES_CONSERVAR` skips every rule except secrets and duplicates. All rules, limits and pattern lists are variables at the top of the script.

After cleaning, close other open terminals (or run `exec zsh` in them) so they don't write their old in-memory history back. Removing a secret from the history does not revoke it: rotate it if it was real.

## Author

Miguel Barra <mbarra.git@gmail.com>
