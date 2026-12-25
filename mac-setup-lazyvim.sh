#!/bin/bash

# ==========================================================
# LazyVim setup — thin wrapper around the dedicated config repo
# https://github.com/mbarradev-debug/lazyvim-config
#
# That repo IS ~/.config/nvim (pinned plugin versions, extras,
# and the LazyVim-Atajos.md cheat sheet). This script just clones
# it into place and runs its own install.sh.
#
# Safe to re-run (idempotent). Existing ~/.config/nvim that isn't
# already this repo is backed up, never deleted.
#
# Author: Miguel Barra <mbarra.git@gmail.com>
# ==========================================================

set -e

NVIM_CONFIG="$HOME/.config/nvim"
# Clone over HTTPS (public repo, works before any SSH key exists);
# pushes still go over SSH.
REPO_URL="https://github.com/mbarradev-debug/lazyvim-config.git"
PUSH_URL="git@github.com:mbarradev-debug/lazyvim-config.git"

echo "Setting up LazyVim (from $REPO_URL)..."
echo ""

# ----------------------------------------------------------
# 1. Back up any pre-existing ~/.config/nvim that isn't this repo
# ----------------------------------------------------------
if [ -d "$NVIM_CONFIG" ]; then
  if [ -d "$NVIM_CONFIG/.git" ] && git -C "$NVIM_CONFIG" remote get-url origin 2>/dev/null | grep -q "lazyvim-config"; then
    echo "~/.config/nvim is already this repo. Pulling latest..."
    git -C "$NVIM_CONFIG" pull --ff-only
  else
    BACKUP="$HOME/.config/nvim.bak.$(date +%Y%m%d%H%M%S)"
    echo "Existing ~/.config/nvim found (not this repo)."
    echo "Backing it up to: $BACKUP"
    mv "$NVIM_CONFIG" "$BACKUP"
  fi
fi

# ----------------------------------------------------------
# 2. Clone the config repo if it's not there yet
# ----------------------------------------------------------
if [ ! -d "$NVIM_CONFIG" ]; then
  echo "Cloning $REPO_URL..."
  git clone "$REPO_URL" "$NVIM_CONFIG"
  git -C "$NVIM_CONFIG" remote set-url --push origin "$PUSH_URL"
fi

# ----------------------------------------------------------
# 3. tree-sitter CLI (nvim-treesitter needs it to build parsers).
#    Without it, LazyVim tries to install it through Mason during
#    the headless plugin sync, races itself ("Package is already
#    installing") and no parsers get compiled.
# ----------------------------------------------------------
if ! command -v tree-sitter &> /dev/null; then
  if command -v brew &> /dev/null; then
    echo "Installing tree-sitter CLI..."
    brew install tree-sitter-cli
  else
    echo "Homebrew not found; LazyVim will try to install tree-sitter via Mason."
  fi
fi

# ----------------------------------------------------------
# 4. External CLI tools the config relies on (VS Code-like features):
#    - lazygit:    <leader>gg  Git panel (≈ Source Control / GitLens)
#    - fd:         faster file search for the picker (<leader><space>)
#    - ripgrep:    project-wide text search (<leader>/, <leader>sg)
#    - lazydocker: <leader>D   containers panel (≈ VS Code Containers)
#    LSP servers, Prettier, ESLint, etc. are NOT installed here: Mason
#    installs them inside Neovim the first time you open a file of
#    that language (check progress with :Mason).
# ----------------------------------------------------------
if command -v brew &> /dev/null; then
  for tool in lazygit fd ripgrep lazydocker; do
    if brew list --formula "$tool" &> /dev/null; then
      echo "$tool is already installed."
    else
      echo "Installing $tool..."
      brew install "$tool"
    fi
  done
else
  echo "Homebrew not found; skipping lazygit, fd, ripgrep and lazydocker."
fi

# ----------------------------------------------------------
# 5. iTerm2: Ctrl+Ñ toggles Neovim's integrated terminal.
#    A terminal only sends Ctrl + letters and a few US-keyboard
#    symbols. LazyVim's Ctrl+/ needs Shift+7 on Spanish/LATAM
#    layouts, so it never arrives. Here Ctrl+Ñ (same key on both
#    layouts, and VS Code's own "toggle terminal" on Spanish
#    keyboards) is mapped to send 0x1f, the byte Neovim reads as
#    Ctrl+/ (<C-_>). Added to the default iTerm2 profile.
#    iTerm2 reads this at launch: quit it (Cmd+Q) and reopen.
# ----------------------------------------------------------
ITERM_DOMAIN="com.googlecode.iterm2"
ITERM_KEY="0xf1-0x40000"   # ñ + Control
if [ -d "/Applications/iTerm.app" ] && defaults read "$ITERM_DOMAIN" "New Bookmarks" &> /dev/null; then
  ITERM_TMP="$(mktemp -t iterm-prefs)"
  defaults export "$ITERM_DOMAIN" "$ITERM_TMP"
  DEFAULT_GUID="$(defaults read "$ITERM_DOMAIN" "Default Bookmark Guid" 2> /dev/null || true)"
  idx=""; i=0
  while guid="$(plutil -extract "New Bookmarks.$i.Guid" raw "$ITERM_TMP" 2> /dev/null)"; do
    if [ -z "$DEFAULT_GUID" ] || [ "$guid" = "$DEFAULT_GUID" ]; then idx=$i; break; fi
    i=$((i + 1))
  done
  if [ -z "$idx" ]; then
    echo "Could not find the default iTerm2 profile; map Ctrl+Ñ by hand (see LazyVim-Atajos.md)."
  elif [ "$(plutil -extract "New Bookmarks.$idx.Keyboard Map.$ITERM_KEY.Text" raw "$ITERM_TMP" 2> /dev/null)" = "0x1f" ]; then
    echo "iTerm2 Ctrl+Ñ mapping already in place."
  else
    plutil -extract "New Bookmarks.$idx.Keyboard Map" raw "$ITERM_TMP" &> /dev/null \
      || plutil -insert "New Bookmarks.$idx.Keyboard Map" -dictionary "$ITERM_TMP"
    plutil -replace "New Bookmarks.$idx.Keyboard Map.$ITERM_KEY" -json '{"Action":11,"Text":"0x1f"}' "$ITERM_TMP"
    defaults import "$ITERM_DOMAIN" "$ITERM_TMP"
    echo "iTerm2: Ctrl+Ñ now toggles Neovim's terminal. Quit iTerm2 (Cmd+Q) and reopen it to apply."
  fi
  rm -f "$ITERM_TMP"
else
  echo "iTerm2 not found; skipping the Ctrl+Ñ key mapping."
fi

# ----------------------------------------------------------
# 6. Delegate to the repo's own bootstrap script (installs
#    Neovim if needed, syncs plugins, symlinks the cheat sheet).
#    The config itself (Tokyo Night Night theme, per-language indentation,
#    Prettier/EditorConfig, F2 rename, tests, Claude Code, etc.)
#    lives in the repo under lua/ and lazyvim.json.
# ----------------------------------------------------------
"$NVIM_CONFIG/install.sh"

# ----------------------------------------------------------
# 7. iTerm2 colors: Tokyo Night Night on the default profile, so the
#    whole window matches Neovim. Uses the official .itermcolors file
#    shipped with the tokyonight.nvim plugin (installed by step 6), so
#    it always matches the plugin version in lazy-lock.json.
#    Written for dark, light and "single" color modes of the profile.
#    iTerm2 reads this at launch: quit it (Cmd+Q) and reopen.
# ----------------------------------------------------------
ITERM_COLORS="$HOME/.local/share/nvim/lazy/tokyonight.nvim/extras/iterm/tokyonight_night.itermcolors"
if [ -d "/Applications/iTerm.app" ] && [ -f "$ITERM_COLORS" ] && defaults read "$ITERM_DOMAIN" "New Bookmarks" &> /dev/null; then
  ITERM_TMP="$(mktemp -t iterm-prefs)"
  defaults export "$ITERM_DOMAIN" "$ITERM_TMP"
  if /usr/bin/python3 -I - "$ITERM_TMP" "$ITERM_COLORS" <<'PY'
import plistlib, sys
prefs_path, colors_path = sys.argv[1], sys.argv[2]
with open(prefs_path, "rb") as f:
    prefs = plistlib.load(f)
with open(colors_path, "rb") as f:
    colors = plistlib.load(f)
profiles = prefs.get("New Bookmarks", [])
guid = prefs.get("Default Bookmark Guid")
profile = next((p for p in profiles if p.get("Guid") == guid), profiles[0] if profiles else None)
if profile is None:
    sys.exit(1)
for key, value in colors.items():
    for suffix in ("", " (Dark)", " (Light)"):
        profile[key + suffix] = value
with open(prefs_path, "wb") as f:
    plistlib.dump(prefs, f)
PY
  then
    defaults import "$ITERM_DOMAIN" "$ITERM_TMP"
    echo "iTerm2: Tokyo Night Night colors applied. Quit iTerm2 (Cmd+Q) and reopen it."
  else
    echo "Could not update iTerm2 colors; import $ITERM_COLORS by hand"
    echo "(Settings > Profiles > Colors > Color Presets > Import...)."
  fi
  rm -f "$ITERM_TMP"
else
  echo "Skipping iTerm2 colors (iTerm2 or the Tokyo Night color file not found)."
fi
