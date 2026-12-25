#!/bin/bash
# Tests Mac Nightly Clean against a throwaway home full of fake files.
# The test build refuses to run anywhere else, so your real files are never involved.
# Author: Miguel Barra
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/home"
PIDS=()
cleanup() {
  [[ ${#PIDS[@]} -eq 0 ]] || kill "${PIDS[@]}" 2>/dev/null
  chflags -R nouchg "$T" 2>/dev/null; chmod -R u+rwX "$T" 2>/dev/null; rm -rf "$T"
}
trap cleanup EXIT
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok    $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL  $1"; }
gone() { if [[ -e "$H/$1" || -L "$H/$1" ]]; then bad "should be deleted: $1"; else ok "deleted: $1"; fi; }
kept() { if [[ -e "$H/$1" || -L "$H/$1" ]]; then ok "kept: $1"; else bad "should be kept: $1"; fi; }
has()  { if grep -qF -- "$2" <<<"$1"; then ok "reported: $2"; else bad "not reported: $2"; fi; }
mk()   { local f; for f in "$@"; do mkdir -p "$H/$(dirname "$f")"; echo "data of $f" > "$H/$f"; done; }
app()  { mkdir -p "$T/Apps/$1.app/Contents"; plutil -create xml1 "$T/Apps/$1.app/Contents/Info.plist"
         plutil -insert CFBundleIdentifier -string "$2" "$T/Apps/$1.app/Contents/Info.plist"; }

swiftc -swift-version 5 -Onone -D TESTING "$HERE/main.swift" "$HERE/Romsets.swift" -o "$T/clean" || exit 1
mkdir -p "$H/Library/Logs" "$T/tmp" "$T/outside"
touch "$H/.nightly-clean-test-home"
export NC_TEST_HOME="$H" NC_TEST_RUNNING="" NC_TEST_DOCKER="$T/docker.sock"
run()  { "$T/clean" "$@" 2>&1; }

app Chrome com.google.Chrome; app Firefox org.mozilla.firefox; app iTerm com.googlecode.iterm2
app Code com.microsoft.VSCode; app Zoom us.zoom.xos

AS="Library/Application Support"
UUID1=0F0F0F0F-0000-4000-8000-000000000001; UUID2=0F0F0F0F-0000-4000-8000-000000000002

PROTECTED=(
  "ROMs/SNES/game.sfc" "ROMs/bios/bios.bin" "RetroArch-Library/saves/a.srm" "RetroArch-Library/cache/x"
  "$AS/RetroArch/config/map.rmp" "$AS/RetroArch/autoconfig/pad.cfg" ".mame/cfg/default.cfg"
  "$AS/fbneo/config/fbneo.ini" "$AS/fbneo/states/sfiii3.fs" "$AS/fbneo/hiscore/a.hi"
  "$AS/Macade/FightcadeRuntime/roms/fbneo/sfiii3.zip" "$AS/Macade/FightcadeRuntime/roms/fbneo/new.zip.part"
  "$AS/Macade/FightcadeRuntime/data/fbneo/macade-gamepads-v1.txt" "$AS/Macade/EmbeddedEmulator/$UUID2/state.dat"
  "Library/Preferences/com.macade.app.plist" "Library/HTTPStorages/com.macade.app/httpstorages.sqlite"
  "Documents/a.log" "Desktop/a" "Pictures/a" "Movies/a" "Music/a" "Workspace/app/.env" "Workspace/app/node_modules/x/i.js"
  "Library/Mobile Documents/a" ".ssh/id_ed25519" "Library/Keychains/k" ".zshrc" ".config/nvim/init.lua"
  "$AS/Claude/data" "Library/Logs/Claude/main.log" "Library/Caches/com.anthropic.claudefordesktop.ShipIt/u"
  "Library/Caches/com.apple.Safari/x" "Library/Caches/CloudKit/x" "Library/Caches/JetBrains/IDE/LocalHistory/h"
  "$AS/Google/Chrome/Default/Preferences" "$AS/Google/Chrome/Default/Cookies" "$AS/Google/Chrome/Default/Login Data"
  "$AS/Firefox/Profiles/p.default/logins.json"
  ".claude/settings.json" ".claude/skills/s/SKILL.md" ".claude/projects/p1/memory/MEMORY.md"
)
UNKNOWN=("Library/Logs/Macade/odd.bin" "Library/Caches/com.macade.app/mystery" "Library/Caches/some-tool/x"
         "$AS/org.gone.tool/data" "Library/Preferences/org.gone.tool.plist")
JUNK_MACADE=("Library/Logs/Macade/fbneo.log" "Library/Caches/com.macade.app/Cache.db"
  "Library/Caches/com.macade.app/fsCachedData/A" "Library/Caches/Macade/Lobby/channels-user.json"
  "Library/Logs/DiagnosticReports/Macade-1.ips")
JUNK_SYSTEM=("Library/Caches/Homebrew/downloads/a.tar.gz" "Library/Caches/Google/Chrome/Default/Cache/a"
  "Library/Caches/Firefox/Profiles/p/cache2/a" "$AS/Google/Chrome/Default/GPUCache/a" "Library/Logs/Homebrew/a.log"
  "Library/Logs/DiagnosticReports/Other-1.ips" ".npm/_cacache/a" ".npm/_logs/a.log" "Library/pnpm/store/v10/files/a"
  ".claude/history.jsonl" ".claude/projects/p1/session.jsonl" ".claude/shell-snapshots/a.sh"
  ".Trash/old project/node_modules/a.js" ".Trash/a.txt" "Downloads/installer.dmg" "Downloads/folder/a.pdf")
ORPHANS=("Library/Caches/org.gone.tool/a" "Library/Logs/org.gone.tool/a.log" "Library/Saved Application State/org.gone.tool.savedState/w")

seed() {
  mk "${PROTECTED[@]}" "${UNKNOWN[@]}" "${JUNK_MACADE[@]}" "${JUNK_SYSTEM[@]}" "${ORPHANS[@]}"
  mkdir -p "$H/$AS/Macade/EmbeddedEmulator/$UUID1"
  mk Downloads/video.mp4.crdownload Downloads/film.mkv Downloads/film.mkv.part Downloads/open.pdf Downloads/new.pdf \
     Downloads/repo/.git/HEAD Downloads/web/.env Downloads/mario.sfc Downloads/pack/bios/x.bin Library/Caches/org.fresh.app/a
  echo old > "$T/tmp/old.txt"; echo new > "$T/tmp/new.txt"
  find "$H/Library/Caches/org.gone.tool" "$H/Library/Logs/org.gone.tool" "$H/Library/Saved Application State" "$T/tmp/old.txt" \
    -exec touch -t 202001010000 {} +
}
state() { (cd "$T" && find home tmp outside Apps ! -path "*/Mac Nightly Clean*" \( -type f -o -type l \) -exec shasum {} + 2>/dev/null | sort -k2); }
guarded() { (cd "$H" && shasum "${PROTECTED[@]}" "${UNKNOWN[@]}"); }

echo "[1] Dry run without Macade installed"
seed
BEFORE="$(state)"; OUT="$(run --dry-run --verbose)"
[[ "$(state)" == "$BEFORE" ]] && ok "the dry run changed nothing" || bad "the dry run changed files"
has "$OUT" "Macade is not installed"; has "$OUT" "Macade:"; has "$OUT" "System:"

echo "[2] Macade not installed or open: its files are left alone"
run --run >/dev/null; for f in "${JUNK_MACADE[@]}"; do kept "$f"; done
app Macade com.macade.app
OUT="$(NC_TEST_RUNNING=com.macade.app,com.google.Chrome,tool:claude run --run)"
has "$OUT" "skipped tonight"; for f in "${JUNK_MACADE[@]}"; do kept "$f"; done
seed
NC_TEST_RUNNING=com.macade.app,com.google.Chrome,tool:claude run --run >/dev/null
kept "Library/Caches/Google/Chrome/Default/Cache/a"; kept ".claude/history.jsonl"; gone "Library/Caches/Firefox/Profiles"

echo "[3] Real run"
seed
echo precious > "$T/outside/file"; mk Library/Caches/Firefox/x
ln -s "$T/outside" "$H/Library/Caches/Homebrew/link"; ln -s "$H/ROMs" "$H/Downloads/roms-link"
rm -rf "$H/Library/Logs/Notion"; ln -s "$H/Documents" "$H/Library/Logs/Notion"
mk Library/Caches/org.videolan.vlc/locked "Library/Logs/zoom.us/a.log"
chflags uchg "$H/Library/Caches/org.videolan.vlc/locked"; chmod 000 "$H/Library/Logs/zoom.us"
find "$H/Downloads" -mindepth 1 -exec touch -t 202001010000 {} + ; touch "$H/Downloads"/{video.mp4.crdownload,film.mkv,film.mkv.part}
tail -f "$H/Downloads/open.pdf" >/dev/null & PIDS+=($!); disown

# Fake Docker: records every request it receives
/usr/bin/python3 -I - "$T" <<'PY' &
import json, os, socketserver, sys, datetime, urllib.parse
from http.server import BaseHTTPRequestHandler
base = sys.argv[1]
def ago(days): return (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%S.123456789Z")
finished = {"aaa1": ago(30), "bbb2": ago(1)}
class Handler(BaseHTTPRequestHandler):
    def address_string(self): return "test"
    def log_message(self, *a): pass
    def answer(self):
        url = urllib.parse.unquote(self.path)
        with open(base + "/docker.log", "a") as f: f.write(self.command + " " + url + "\n")
        body, code = [], 200
        if url == "/_ping": body = "OK"
        elif url.startswith("/containers/json"): body = [{"Id": i, "SizeRw": 2048} for i in finished]
        elif self.command == "DELETE": code = 204
        elif url.startswith("/containers/"): body = {"Created": ago(60), "State": {"Running": False, "FinishedAt": finished[url.split("/")[2]]}}
        elif url.startswith("/images/prune"): body = {"ImagesDeleted": [{"Deleted": "x"}], "SpaceReclaimed": 4096}
        elif url.startswith("/images/json"): body = [{"Size": 4096}]
        elif url.startswith("/build/prune"): body = {"CachesDeleted": ["c"], "SpaceReclaimed": 8192}
        elif url.startswith("/system/df"): body = {"BuildCache": [{"Size": 8192, "InUse": False, "LastUsedAt": ago(9)}, {"Size": 1, "InUse": False, "LastUsedAt": ago(2)}]}
        data = b"" if code == 204 else json.dumps(body).encode()
        self.send_response(code); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    do_GET = do_POST = do_DELETE = answer
socketserver.UnixStreamServer(base + "/docker.sock", Handler).serve_forever()
PY
PIDS+=($!); disown
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -S "$T/docker.sock" ]] && break; sleep 0.3; done

OUT="$(run --dry-run --verbose)"
if grep -qF -- "- installer.dmg" <<<"$OUT"; then bad "a download from the last 10 minutes was selected"; else ok "downloads from the last 10 minutes are kept"; fi
export NC_TEST_CLOCK_OFFSET=3600   # one hour later
if grep -qE '^(POST|DELETE)' "$T/docker.log"; then bad "the dry run changed Docker"; else ok "the dry run only read from Docker"; fi
G="$(guarded)"; OUT="$(run --run)"; echo "$OUT" | sed 's/^/      | /'
[[ "$(guarded)" == "$G" ]] && ok "every protected and unknown file is identical" || bad "protected files changed"
for f in "${PROTECTED[@]}" "${UNKNOWN[@]}"; do [[ -e "$H/$f" ]] || bad "missing: $f"; done
for f in "${JUNK_MACADE[@]}" "${JUNK_SYSTEM[@]}" "${ORPHANS[@]}" "$AS/Macade/EmbeddedEmulator/$UUID1"; do gone "$f"; done
for f in video.mp4.crdownload film.mkv film.mkv.part open.pdf repo/.git/HEAD web/.env mario.sfc pack/bios/x.bin; do kept "Downloads/$f"; done
gone "Downloads/new.pdf"; gone "Downloads/roms-link"; kept "ROMs/SNES/game.sfc"; kept "Library/Caches/org.fresh.app/a"
gone "Library/Caches/Homebrew/link"
[[ -f "$T/outside/file" ]] && ok "a symlink target outside home is untouched" || bad "followed a symlink"
[[ -f "$H/Documents/a.log" ]] && ok "a symlinked log folder was not followed" || bad "followed a symlinked folder"
[[ ! -e "$T/tmp/old.txt" && -e "$T/tmp/new.txt" ]] && ok "only old temporary files were deleted" || bad "temporary files"
kept "Library/Caches/org.videolan.vlc/locked"
has "$OUT" "in use, kept: open.pdf"; has "$OUT" "org.videolan.vlc/locked"; has "$OUT" "zoom.us: Permission denied"; has "$OUT" "Library/Logs/Notion: it is a symlink"
has "$OUT" "possible leftovers in Preferences"; has "$OUT" "Errors: 2"

echo "[4] Docker"
LOG="$(grep -E '^(POST|DELETE)' "$T/docker.log")"; echo "$LOG" | sed 's/^/      | /'
EXPECTED='DELETE /containers/aaa1?v=0&force=0
POST /images/prune?filters={"dangling":["true"]}
POST /build/prune?all=true&filters={"until":["168h"]}'
[[ "$LOG" == "$EXPECTED" ]] && ok "only old containers, dangling images and old build cache; never volumes" || bad "unexpected Docker calls"

echo "[5] Arcade ROMs in Downloads"
# pack ARCHIVE FILE...: creates an archive in Downloads holding files with those names
pack() {
  local out="$H/Downloads/$1" d="$T/pack" f format=zip; shift
  [[ "$out" != *.7z ]] || format=7zip
  rm -rf "$d"; mkdir -p "$d"
  for f in "$@"; do mkdir -p "$d/$(dirname "$f")"; echo "$f" > "$d/$f"; done
  mkdir -p "$(dirname "$out")"; (cd "$d" && /usr/bin/bsdtar --format "$format" -cf "$out" -- *)
}
pack sfiii3.zip readme.txt; pack "SF2 (1).zip" readme.txt; pack kof98.7z readme.txt; pack neogeo.zip notes.txt
pack unlisted-set.zip u1.bin u2.ic5; pack chips.7z 10.6e 11.7e; pack mygame.zip game.sfc; pack mixed.zip notes.txt prog.key
pack nested.zip inner.zip; pack bundle/inside.zip a.rom
echo "not a zip" > "$H/Downloads/broken.zip"
pack invoices.zip january.pdf "photos/me.jpg" README; pack site.7z index.html app.js; pack tool.zip Tool.app/Contents/MacOS/Tool
pack folder2/report.zip report.docx; pack "nota.zip" ñandú.txt
OUT="$(run --run)"; echo "$OUT" | grep Downloads | sed 's/^/      | /'
for f in sfiii3.zip "SF2 (1).zip" kof98.7z neogeo.zip unlisted-set.zip chips.7z mygame.zip mixed.zip nested.zip bundle/inside.zip broken.zip; do kept "Downloads/$f"; done
for f in invoices.zip site.7z tool.zip folder2/report.zip nota.zip; do gone "Downloads/$f"; done
has "$OUT" "sfiii3.zip: known MAME/FBNeo romset"; has "$OUT" "unlisted-set.zip: possible ROM"
grep -q "unlisted-set.zip: possible ROM" "$H/Library/Logs/mac-nightly-clean.log" && ok "the doubtful zip is in the log" || bad "doubtful zip not logged"

echo "[6] Disc images and console ROMs in Downloads"
D=(.iso .bin .cue .img .ccd .sub .mdf .mds .chd .pbp .ecm .m3u .cso .sfc .gba .n64 .nds .3ds .rvz .rom)
for x in "${D[@]}"; do mk "Downloads/loose$x" "Downloads/in$x/nested/game$x" "Downloads/in$x/notes.txt"; done
mk "Downloads/Crash (USA).bin" "Downloads/Crash (USA).cue" "Downloads/Saturn Game.ISO" "Downloads/old.iso.part" "Downloads/game.7z.001"
FF7="Downloads/Final Fantasy VII"
mk "$FF7/Disc 1/ff7-1.bin" "$FF7/Disc 1/ff7-1.cue" "$FF7/Disc 2/ff7-2.bin" "$FF7/Disc 2/ff7-2.cue" "$FF7/Disc 3/ff7-3.bin" \
   "$FF7/Disc 3/ff7-3.cue" "$FF7/ff7.m3u" "$FF7/cover.jpg" "$FF7/manual.pdf" "$FF7/setup.dmg"
mk Downloads/App.dmg Downloads/App.pkg Downloads/installers/Other.dmg Downloads/installers/Other.pkg Downloads/notes.md
head -c 131072 /dev/zero > "$H/Downloads/sonic.md"
pack disc.zip track.bin track.cue; pack "my dump.zip" "Sonic (USA).md"; pack code.zip README.md index.js
(cd "$T/pack" && tar -czf "$H/Downloads/code.tar.gz" README.md index.js); echo raw | gzip > "$H/Downloads/game.iso.gz"
touch -t 202001010000 "$H/Downloads/old.iso.part"
BEFORE="$(cd "$H/$FF7" && find . -type f -exec shasum {} + | sort)"
OUT="$(run --run)"; echo "$OUT" | grep Downloads | sed 's/^/      | /'
for x in "${D[@]}"; do kept "Downloads/loose$x"; kept "Downloads/in$x/nested/game$x"; kept "Downloads/in$x/notes.txt"; done
for f in "Crash (USA).bin" "Crash (USA).cue" "Saturn Game.ISO" old.iso.part game.7z.001 sonic.md disc.zip "my dump.zip" game.iso.gz; do kept "Downloads/$f"; done
[[ "$(cd "$H/$FF7" && find . -type f -exec shasum {} + | sort)" == "$BEFORE" ]] && ok "the multi-disc folder is complete and identical" || bad "the multi-disc folder changed"
for f in App.dmg App.pkg installers notes.md code.zip code.tar.gz; do gone "Downloads/$f"; done
for f in "Crash (USA).bin" "Crash (USA).cue" "Saturn Game.ISO" "Final Fantasy VII"; do
  grep -qF "Downloads/$f: looks like ROMs, disc images" "$H/Library/Logs/mac-nightly-clean.log" && ok "in the log: $f" || bad "not in the log: $f"
done

echo "[7] Log, second run and safety switches"
[[ -s "$H/Library/Logs/mac-nightly-clean.log" ]] && ok "the log was written" || bad "no log"
G="$(guarded)"; run --run >/dev/null; [[ "$(guarded)" == "$G" ]] && ok "a second run is harmless" || bad "second run"
"$T/clean" >/dev/null 2>&1; [[ "$(guarded)" == "$G" ]] && ok "without --run nothing is cleaned" || bad "ran without --run"
(cd "$T" && NC_TEST_HOME="$T/outside" ./clean --run >/dev/null 2>&1) && bad "ran outside the test home" || ok "the test build refuses other folders"


echo "[8] Full Disk Access is optional"
chflags -R nouchg "$H/Library/Caches"; chmod 755 "$H/Library/Logs/zoom.us"   # the two real errors from [3]
mk Downloads/later.txt .Trash/later.txt Library/Caches/Homebrew/again
export NC_TEST_CLOCK_OFFSET=7200
OUT="$(NC_TEST_NO_ACCESS=1 run --run)"
has "$OUT" "~/.Trash: skipped (optional permission)"; has "$OUT" "~/Downloads: skipped (optional permission)"; has "$OUT" "Errors: 0"
kept Downloads/later.txt; kept .Trash/later.txt; gone Library/Caches/Homebrew/again
chmod 000 "$H/Library/Logs/zoom.us"; OUT="$(NC_TEST_NO_ACCESS=1 run --run)"; chmod 755 "$H/Library/Logs/zoom.us"
has "$OUT" "zoom.us: Permission denied"; has "$OUT" "Errors: 1"
chmod 000 "$H/.Trash"; OUT="$(run --run)"; chmod 700 "$H/.Trash"
has "$OUT" "the Trash and Downloads were skipped: ~/.Trash: Permission denied"; has "$OUT" "Errors: 1"; kept Downloads/later.txt
OUT="$(run --run)"; gone Downloads/later.txt; gone .Trash/later.txt; has "$OUT" "Errors: 0"

echo
echo "Passed: $PASS  Failed: $FAIL"
[[ "$FAIL" -eq 0 ]]
