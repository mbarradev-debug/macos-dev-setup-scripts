#!/bin/bash
# Sets up a freshly formatted Mac with one command, nightly cleanup included.
# Author: Miguel Barra
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/mbarradev-debug/macos-dev-setup-scripts/main/setup.sh)"
#
# Asks for the administrator password once, at the start. A failing step is
# reported and the rest continues. The steps only you can do come together
# at the end, and no permission screen is opened. Safe to run again.
set -uo pipefail

REPO_HTTPS="https://github.com/mbarradev-debug/macos-dev-setup-scripts.git"
REPO_SSH="git@github.com:mbarradev-debug/macos-dev-setup-scripts.git"
REPO_DIR="$HOME/Documents/scripts"
SSH_KEY="$HOME/.ssh/id_ed25519_github_personal.pub"
DONE=(); FAILED=()

[[ "$(uname -s)" == "Darwin" ]] || { echo "This script only works on macOS."; exit 1; }
[[ "$(id -u)" -ne 0 ]] || { echo "Do not run this with sudo; it asks for the password itself."; exit 1; }

# --- Administrator password, once ---------------------------------------------
# Homebrew drops the sudo session on every install, so "sudo -v" at the start is
# not enough. The password stays in this shell's memory and is handed to sudo
# through a private pipe; it is never written to disk or passed as an argument.
PRIVATE="$(mktemp -d)"
FEEDER=""
cleanup() {
  [[ -z "$FEEDER" ]] || kill "$FEEDER" 2>/dev/null
  rm -rf "$PRIVATE"
  /usr/bin/sudo -k 2>/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT TERM

ask_password_once() {
  local password="" attempt
  for attempt in 1 2 3; do
    printf 'Administrator password (asked only once): '
    IFS= read -rs password </dev/tty; echo
    if printf '%s\n' "$password" | /usr/bin/sudo -k -S -p '' -v 2>/dev/null; then break; fi
    password=""
    echo "That password was not accepted."
  done
  [[ -n "$password" ]] || { echo "Could not get administrator access."; exit 1; }

  mkfifo -m 600 "$PRIVATE/pipe"
  printf '#!/bin/bash\nexec /bin/cat "%s/pipe"\n' "$PRIVATE" > "$PRIVATE/askpass"
  printf '#!/bin/bash\nexec /usr/bin/sudo -A "$@"\n' > "$PRIVATE/sudo"
  chmod 700 "$PRIVATE/askpass" "$PRIVATE/sudo"
  ( trap - EXIT INT TERM
    while kill -0 $$ 2>/dev/null; do printf '%s\n' "$password" > "$PRIVATE/pipe"; sleep 0.3; done ) &
  FEEDER=$!
  disown "$FEEDER"
  export SUDO_ASKPASS="$PRIVATE/askpass" PATH="$PRIVATE:$PATH"
}

step() {
  local name="$1"; shift
  echo; echo "=== $name ==="
  if "$@"; then DONE+=("$name"); else FAILED+=("$name"); echo "[!] $name failed; continuing with the rest."; fi
}

# --- Automatic steps ----------------------------------------------------------
command_line_tools() {
  if xcode-select -p >/dev/null 2>&1; then echo "Already installed."; return 0; fi
  # This marker makes softwareupdate offer the Command Line Tools without the popup.
  local marker=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress label
  touch "$marker"
  label="$(softwareupdate -l 2>/dev/null | sed -n 's/^\* Label: \(Command Line Tools.*\)$/\1/p' | sort -V | tail -n 1)"
  [[ -n "$label" ]] && sudo softwareupdate -i "$label" --verbose
  rm -f "$marker"
  xcode-select -p >/dev/null 2>&1
}

get_repo() {
  if [[ -d "$REPO_DIR/.git" ]]; then echo "Already at $REPO_DIR."; return 0; fi
  git clone "$REPO_HTTPS" "$REPO_DIR" || return 1
  git -C "$REPO_DIR" remote set-url --push origin "$REPO_SSH"
}

load_tools() {
  [[ -x /opt/homebrew/bin/brew ]] && eval "$(/opt/homebrew/bin/brew shellenv)"
  export NVM_DIR="$HOME/.nvm"
  # nvm is not written for "set -u"
  set +u; [[ -s "$NVM_DIR/nvm.sh" ]] && . "$NVM_DIR/nvm.sh"; set -u
  export PATH="$PRIVATE:$HOME/.local/bin:$PATH"
}

work_repos_ready() {
  [[ "$(ssh -G github-work 2>/dev/null | awk '/^hostname /{print $2}')" != "github-work" ]]
}

github_ready() {
  ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 | grep -q "successfully authenticated"
}

# --- Manual steps, together at the end ----------------------------------------
manual_steps() {
  echo; echo "=== Last part: what only you can do ==="
  echo; echo "1) SSH key on GitHub"
  if github_ready; then
    echo "[OK] GitHub already accepts your key."
  elif [[ -f "$SSH_KEY" ]]; then
    pbcopy < "$SSH_KEY"
    open "https://github.com/settings/ssh/new"
    echo "[ACTION] The public key is on the clipboard: paste it in the page that just opened."
  fi
  if ! work_repos_ready; then
    echo; echo "2) Work repos"
    echo "[ACTION] Add your work key and a github-work block to ~/.ssh/config (see SETUP.md),"
    echo "         then run setup.sh again: it clones them and skips everything else."
  fi
}

optional_permissions() {
  cat <<'LIST'

=== Optional permissions ===
Nothing here is required. To turn one on: System Settings > Privacy & Security.
  Mac Nightly Clean  Full Disk Access   also clean the Trash and Downloads every night
  iTerm2             Full Disk Access   let commands read protected folders (Trash, Safari, Mail)
  iTerm2             Accessibility      let commands control windows and the keyboard
  iTerm2             App Management     let commands update or delete installed apps
  iTerm2             Developer Tools    run your own unsigned programs without extra checks
LIST
}

# --- Run ----------------------------------------------------------------------
main() {
  echo "Mac setup: everything runs on its own after the password."
  ask_password_once
  export NONINTERACTIVE=1 HOMEBREW_NO_ENV_HINTS=1

  step "Command Line Tools" command_line_tools
  step "This repo" get_repo
  cd "$REPO_DIR" || { echo "The repo is not available; cannot continue."; exit 1; }

  step "Base system" ./mac-setup-base.sh
  load_tools
  step "CLI tools" ./mac-install-cli-tools.sh
  load_tools
  step "GUI apps" ./mac-install-gui-apps.sh
  step "LazyVim" ./mac-setup-lazyvim.sh
  step "Shell history options" ./mac-clean-zsh-history.sh --instalar-zshrc
  step "SSH key for GitHub" ./mac-setup-ssh-github.sh
  if work_repos_ready; then step "Work repos" ./mac-clone-repos.sh; fi
  step "Nightly cleanup" nightly-clean/install.sh
  # Last on purpose: once Touch ID is on, sudo asks for the fingerprint first.
  if [[ -d /Applications/iTerm.app ]]; then step "Touch ID for sudo" ./mac-setup-iterm-permissions.sh --auto; fi

  manual_steps
  optional_permissions

  echo; echo "=== Summary ==="
  local name
  for name in ${DONE[@]+"${DONE[@]}"}; do echo "  [OK]     $name"; done
  for name in ${FAILED[@]+"${FAILED[@]}"}; do echo "  [FAILED] $name"; done
  if [[ ${#FAILED[@]} -gt 0 ]]; then
    echo "Fix the cause and run setup.sh again: finished steps are skipped."
    return 1
  fi
  echo "Close and reopen the terminal to load the new shell."
}

main
