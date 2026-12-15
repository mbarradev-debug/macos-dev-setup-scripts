#!/bin/bash

# ==========================================================
# Essential CLI tools setup for Mac
# Stack: React / Next.js / TypeScript / PostgreSQL / Vercel
#
# Author: Miguel Barra <mbarra.git@gmail.com>
# ==========================================================

set -e

echo "Starting installation of essential tools..."
echo ""

# ----------------------------------------------------------
# 0. sudo: ask for the password once and keep it active
#    A background loop refreshes the sudo timestamp until the
#    script ends; the EXIT trap stops it (also on error or Ctrl-C).
#    The loop also stops by itself if this script is gone.
# ----------------------------------------------------------
echo "Requesting your administrator password (only once)..."
sudo -v
while true; do
  sudo -n true
  sleep 50
  kill -0 "$$" 2> /dev/null || exit
done 2> /dev/null &
SUDO_KEEPALIVE_PID=$!
trap 'kill "$SUDO_KEEPALIVE_PID" 2> /dev/null' EXIT
echo ""

# ----------------------------------------------------------
# 1. Homebrew (base package manager for everything else)
#    NONINTERACTIVE=1: official installer option, skips the
#    "Press RETURN to continue" prompt and uses the sudo session
#    opened above (sudo -n) instead of asking for the password.
# ----------------------------------------------------------
if ! command -v brew &> /dev/null; then
  echo "Homebrew not found. Installing..."
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  # Add Homebrew to PATH (Apple Silicon)
  if [[ $(uname -m) == "arm64" ]]; then
    echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
    eval "$(/opt/homebrew/bin/brew shellenv)"
  fi
else
  echo "Homebrew is already installed."
fi

echo ""
echo "Updating Homebrew..."
brew update

# ----------------------------------------------------------
# 2. Git (version control)
# ----------------------------------------------------------
if ! command -v git &> /dev/null; then
  echo "Installing Git..."
  brew install git
else
  echo "Git is already installed."
fi

# ----------------------------------------------------------
# 3. GitHub CLI (manage repos, PRs, issues from the terminal)
# ----------------------------------------------------------
if ! command -v gh &> /dev/null; then
  echo "Installing GitHub CLI..."
  brew install gh
else
  echo "GitHub CLI is already installed."
fi

# ----------------------------------------------------------
# 4. nvm (Node.js version manager)
# ----------------------------------------------------------
export NVM_DIR="$HOME/.nvm"
if [ ! -d "$NVM_DIR" ]; then
  echo "Installing nvm..."
  curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.1/install.sh | bash
else
  echo "nvm is already installed."
fi

# Load nvm into this shell (also on re-runs, so npm is available below)
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"

if ! command -v node &> /dev/null; then
  echo "Installing Node.js 24 with nvm..."
  nvm install 24
  nvm alias default 24
else
  echo "Node.js is already installed ($(node --version))."
fi

# ----------------------------------------------------------
# 5. Vercel CLI (deploy your Next.js projects)
# ----------------------------------------------------------
if ! command -v npm &> /dev/null; then
  echo "npm not available (nvm/Node.js failed to load). Skipping Vercel CLI."
elif ! command -v vercel &> /dev/null; then
  echo "Installing Vercel CLI..."
  npm install -g vercel
else
  echo "Vercel CLI is already installed."
fi

# ----------------------------------------------------------
# 6. PostgreSQL client (psql)
# ----------------------------------------------------------
if ! command -v psql &> /dev/null; then
  echo "Installing PostgreSQL client (libpq)..."
  brew install libpq
  brew link --force libpq
else
  echo "PostgreSQL client is already installed."
fi

# ----------------------------------------------------------
# 7. Neovim (terminal text editor)
# ----------------------------------------------------------
if ! command -v nvim &> /dev/null; then
  echo "Installing Neovim..."
  brew install neovim
else
  echo "Neovim is already installed."
fi

if [ ! -f "$HOME/.config/nvim/init.lua" ]; then
  echo "Creating minimal Neovim config at ~/.config/nvim..."
  mkdir -p "$HOME/.config/nvim"
  cat > "$HOME/.config/nvim/init.lua" <<'EOF'
-- Minimal initial configuration
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.mouse = "a"
vim.opt.clipboard = "unnamedplus"
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.expandtab = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 2
vim.g.mapleader = " "
EOF
else
  echo "A Neovim config already exists at ~/.config/nvim."
fi

# ----------------------------------------------------------
# 8. tree (visualize directory structure)
# ----------------------------------------------------------
if ! command -v tree &> /dev/null; then
  echo "Installing tree..."
  brew install tree
else
  echo "tree is already installed."
fi

# ----------------------------------------------------------
# 9. tmux (terminal multiplexer)
# ----------------------------------------------------------
if ! command -v tmux &> /dev/null; then
  echo "Installing tmux..."
  brew install tmux
else
  echo "tmux is already installed."
fi

if [ ! -f "$HOME/.tmux.conf" ]; then
  echo "Creating minimal tmux config at ~/.tmux.conf..."
  cat > "$HOME/.tmux.conf" <<'EOF'
# Minimal initial configuration
set -g mouse on
set -g base-index 1
setw -g pane-base-index 1
set -g history-limit 10000

# More comfortable prefix: Ctrl-a instead of Ctrl-b
unbind C-b
set -g prefix C-a
bind C-a send-prefix

# Reload config with prefix + r
bind r source-file ~/.tmux.conf \; display "Config reloaded"
EOF
else
  echo "A tmux config already exists at ~/.tmux.conf."
fi

# ----------------------------------------------------------
# 10. Search and productivity: ripgrep, fzf, bat, eza
# ----------------------------------------------------------
if ! command -v rg &> /dev/null; then
  echo "Installing ripgrep..."
  brew install ripgrep
else
  echo "ripgrep is already installed."
fi

if ! command -v fzf &> /dev/null; then
  echo "Installing fzf..."
  brew install fzf
  # These three flags answer all of fzf's install questions, so it never prompts
  "$(brew --prefix)/opt/fzf/install" --key-bindings --completion --no-update-rc
else
  echo "fzf is already installed."
fi

if ! command -v bat &> /dev/null; then
  echo "Installing bat..."
  brew install bat
else
  echo "bat is already installed."
fi

if ! command -v eza &> /dev/null; then
  echo "Installing eza..."
  brew install eza
else
  echo "eza is already installed."
fi

# ----------------------------------------------------------
# 11. Utilities: jq, htop, direnv
# ----------------------------------------------------------
if ! command -v jq &> /dev/null; then
  echo "Installing jq..."
  brew install jq
else
  echo "jq is already installed."
fi

if ! command -v htop &> /dev/null; then
  echo "Installing htop..."
  brew install htop
else
  echo "htop is already installed."
fi

if ! command -v direnv &> /dev/null; then
  echo "Installing direnv..."
  brew install direnv
  if ! grep -q "direnv hook zsh" "$HOME/.zshrc" 2>/dev/null; then
    echo 'eval "$(direnv hook zsh)"' >> "$HOME/.zshrc"
  fi
else
  echo "direnv is already installed."
fi

# ----------------------------------------------------------
# 12. Watchman
#     Docker is not installed here: Docker Desktop (cask "docker" in
#     mac-install-gui-apps.sh) provides docker and docker compose.
#     Installing the "docker" formula here would block that cask.
# ----------------------------------------------------------
if ! command -v watchman &> /dev/null; then
  echo "Installing Watchman..."
  brew install watchman
else
  echo "Watchman is already installed."
fi

# ----------------------------------------------------------
# 13. More Homebrew CLI tools
#     - Dev: uv (Python), xcodegen (Xcode projects), glslang (shaders)
#     - Media: exiftool, imagemagick, mpv, whisper.cpp
#     - Apple Silicon monitors: macmon, mactop
# ----------------------------------------------------------
for formula in uv xcodegen glslang exiftool imagemagick mpv whisper.cpp macmon mactop; do
  if ! brew list --formula "$formula" &> /dev/null; then
    echo "Installing $formula..."
    brew install "$formula"
  else
    echo "$formula is already installed."
  fi
done

# ----------------------------------------------------------
# 14. NestJS CLI (global npm package)
# ----------------------------------------------------------
if ! command -v npm &> /dev/null; then
  echo "npm not available (nvm/Node.js failed to load). Skipping NestJS CLI."
elif ! command -v nest &> /dev/null; then
  echo "Installing NestJS CLI..."
  npm install -g @nestjs/cli
else
  echo "NestJS CLI is already installed."
fi

# ----------------------------------------------------------
# 15. Claude Code (native installer, goes to ~/.local/bin)
# ----------------------------------------------------------
if ! command -v claude &> /dev/null && [ ! -x "$HOME/.local/bin/claude" ]; then
  echo "Installing Claude Code..."
  curl -fsSL https://claude.ai/install.sh | bash
else
  echo "Claude Code is already installed."
fi

# The native installer puts claude in ~/.local/bin, which is not in PATH by default
if ! grep -qF 'export PATH="$HOME/.local/bin:$PATH"' "$HOME/.zshrc" 2>/dev/null; then
  echo "Adding ~/.local/bin to PATH in ~/.zshrc..."
  echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.zshrc"
fi
export PATH="$HOME/.local/bin:$PATH"

echo ""
echo "Done! Installed tools:"
echo "   - Homebrew"
echo "   - Git"
echo "   - GitHub CLI (gh)"
echo "   - nvm + Node.js 24"
echo "   - Vercel CLI"
echo "   - psql (PostgreSQL client)"
echo "   - Neovim (+ minimal config at ~/.config/nvim)"
echo "   - tree"
echo "   - tmux (+ minimal config at ~/.tmux.conf, prefix Ctrl-a)"
echo "   - ripgrep, fzf, bat, eza"
echo "   - jq, htop, direnv"
echo "   - Watchman"
echo "   - uv, xcodegen, glslang"
echo "   - exiftool, imagemagick, mpv, whisper.cpp"
echo "   - macmon, mactop"
echo "   - NestJS CLI (nest)"
echo "   - Claude Code (claude)"
echo ""
echo "Close and reopen your terminal (or run 'source ~/.zprofile' and 'source ~/.zshrc') for everything to take effect."
