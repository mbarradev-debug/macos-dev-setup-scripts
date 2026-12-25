#!/bin/bash
# Builds, installs and schedules Mac Nightly Clean. Safe to run again.
# Author: Miguel Barra
set -euo pipefail

usage() {
  echo "Usage: install.sh [--no-schedule | --check-access | --launchd-dry-run | --guide]"
  echo "  (no option)        Build if needed, install and schedule every day at 00:00"
  echo "  --no-schedule      Build if needed and install, without scheduling"
  echo "  --check-access     Ask launchd to check Full Disk Access (deletes nothing)"
  echo "  --launchd-dry-run  Run a dry run from launchd (deletes nothing)"
  echo "  --guide            Optional: open the Full Disk Access screen, to also clean Trash and Downloads"
}

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="com.mbarra.mac-nightly-clean"
APP="$HOME/Applications/Mac Nightly Clean.app"
BIN="$APP/Contents/MacOS/mac-nightly-clean"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

[[ "$(id -u)" -ne 0 ]] || { echo "Do not run this with sudo."; exit 1; }

# Changes only when the sources change, so the permission survives re-runs.
source_hash() {
  cat "$HERE/main.swift" "$HERE/Romsets.swift" "$HERE/Info.plist" | shasum -a 256 | cut -d' ' -f1
}

install_app() {
  local hash built
  hash="$(source_hash)"
  built="$(cat "$APP/Contents/Resources/source.sha256" 2>/dev/null || true)"
  if [[ "$built" == "$hash" ]] && codesign --verify --strict "$APP" 2>/dev/null; then
    echo "[+] Mac Nightly Clean is up to date; not rebuilding, so its permission is kept."
    return
  fi
  echo "[+] Building Mac Nightly Clean..."
  local new="$WORK/Mac Nightly Clean.app"
  mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources" "$HOME/Applications"
  cp "$HERE/Info.plist" "$new/Contents/Info.plist"
  echo "$hash" > "$new/Contents/Resources/source.sha256"
  swiftc -swift-version 5 -O "$HERE/main.swift" "$HERE/Romsets.swift" -o "$new/Contents/MacOS/mac-nightly-clean"
  # The signature seals the app: if anything modifies it, macOS drops the permission.
  # The hardened runtime stops other programs from injecting code into it.
  codesign --force --options runtime --identifier "$LABEL" --sign - "$new"
  codesign --verify --strict "$new"
  rm -rf "$APP"
  mv "$new" "$APP"
  echo "[+] Installed at $APP"
  [[ -z "$built" ]] || echo "[i] The program changed: if you had given it Full Disk Access (optional), turn it on again."
}

schedule() {
  local plist="$WORK/$LABEL.plist"
  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>AssociatedBundleIdentifiers</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN</string>
        <string>--run</string>
    </array>
    <!-- Every day at 00:00. If the Mac is asleep, launchd runs it on wake. -->
    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>0</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>
    <key>ProcessType</key>
    <string>Background</string>
    <key>LowPriorityIO</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/dev/null</string>
    <key>StandardErrorPath</key>
    <string>$HOME/Library/Logs/mac-nightly-clean.launchd.log</string>
</dict>
</plist>
PLIST
  plutil -lint -s "$plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  if cmp -s "$plist" "$AGENT" && launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    echo "[+] The nightly job is already scheduled."
    return
  fi
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  cp "$plist" "$AGENT"
  # bootout is asynchronous, so the first bootstrap may need a retry
  local try
  for try in 1 2 3 4 5; do
    launchctl bootstrap "$DOMAIN" "$AGENT" 2>/dev/null && break
    sleep 1
  done
  launchctl print "$DOMAIN/$LABEL" >/dev/null
  echo "[+] Scheduled every day at 00:00."
}

# Runs the app once as a temporary launchd job and prints its output. Launching it
# from a terminal would prove nothing: it would borrow the terminal's permission.
run_from_launchd() {
  local option="$1" job="$LABEL.test" i
  [[ "$option" == "--check-access" || "$option" == "--dry-run" ]] || return 2
  [[ -x "$BIN" ]] || { echo "Mac Nightly Clean is not installed."; return 1; }
  : > "$WORK/out"
  plutil -create xml1 "$WORK/$job.plist"
  plutil -insert Label -string "$job" "$WORK/$job.plist"
  plutil -insert ProgramArguments -json "[\"$BIN\",\"$option\"]" "$WORK/$job.plist"
  plutil -insert RunAtLoad -bool true "$WORK/$job.plist"
  plutil -insert StandardOutPath -string "$WORK/out" "$WORK/$job.plist"
  plutil -insert StandardErrorPath -string "$WORK/out" "$WORK/$job.plist"
  launchctl bootout "$DOMAIN/$job" 2>/dev/null || true
  launchctl bootstrap "$DOMAIN" "$WORK/$job.plist"
  for i in $(seq 1 240); do
    grep -qE '^FULL_DISK_ACCESS=|^  Errors: |nothing was cleaned|already running' "$WORK/out" && break
    sleep 0.25
  done
  launchctl bootout "$DOMAIN/$job" 2>/dev/null || true
  cat "$WORK/out"
}

has_access() { run_from_launchd --check-access | grep -q '^FULL_DISK_ACCESS=yes'; }

guide() {
  if has_access; then
    echo "[OK] Mac Nightly Clean has Full Disk Access (checked from launchd)."
    return
  fi
  echo "[ACTION] Privacy & Security > Full Disk Access: turn on \"Mac Nightly Clean\"."
  echo "         If it is not in the list, drag it there from the Finder window that just opened."
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles" || true
  open -R "$APP" || true
}

case "${1:-}" in
  "")                install_app; schedule ;;
  --no-schedule)     install_app ;;
  --check-access)    run_from_launchd --check-access ;;
  --launchd-dry-run) run_from_launchd --dry-run ;;
  --guide)           guide ;;
  -h|--help)         usage ;;
  *)                 usage; exit 2 ;;
esac
