#!/bin/bash
# Starts or stops the automatic installs in update.sh on this Mac.
#
#   blood/ship/install.sh          copy update.sh into place, check every 2 minutes, serve the iPhone page
#   blood/ship/install.sh --share  use both App Group profiles (see README.md)
#   blood/ship/install.sh --off    stop checking and take the page down; installed apps stay
#
# Run it again after changing update.sh: the copy keeps working when this checkout is gone.
set -euo pipefail
cd "$(dirname "$0")"
label=com.tobygodat.inkling-blood-update
state=$HOME/.local/share/inkling-blood
agents=$HOME/Library/LaunchAgents
port=10443
page=com.tobygodat.inkling-blood-page
local=19443
case ${1:-} in
  ""|--off) mode=plain ;;
  --share) mode=share ;;
  *) echo "usage: $0 [--share|--off]" >&2; exit 2 ;;
esac
stop() { launchctl bootout "gui/$UID/$1" 2>/dev/null || true; }
stop $label
stop $page
if [[ ${1:-} == --off ]]; then
  rm -f "$agents/$label.plist" "$agents/$page.plist"
  tailscale serve --https=$port off
  exit
fi
mkdir -p "$state/site"
install -m 755 update.sh "$state/update.sh"
install -m 644 phone.py "$state/phone.py"
# agent <label> <log> <launchd keys> <argument>...
agent() {
  local to="$agents/$1.plist" log=$2 keys=$3 argument
  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo "<plist version=\"1.0\"><dict><key>Label</key><string>$1</string><key>ProgramArguments</key><array>"
    for argument in "${@:4}"; do echo "<string>$argument</string>"; done
    echo "</array>$keys<key>RunAtLoad</key><true/><key>ProcessType</key><string>Background</string>"
    echo "<key>LimitLoadToSessionType</key><string>Aqua</string>"
    echo "<key>StandardOutPath</key><string>$log</string><key>StandardErrorPath</key><string>$log</string></dict></plist>"
  } > "$to"
  plutil -lint -s "$to"
  launchctl bootstrap "gui/$UID" "$to"
}
# Tailscale's Mac app can't serve a folder itself, so a server only this Mac can reach sits behind it.
agent $page /dev/null "<key>KeepAlive</key><true/>" \
  /usr/bin/python3 -m http.server $local --bind 127.0.0.1 --directory "$state/site"
tailscale serve --bg --https=$port http://127.0.0.1:$local >/dev/null
agent $label "$state/update.log" "<key>StartInterval</key><integer>120</integer>" "$state/update.sh" "$mode"
echo "Checking every 2 minutes. Log: $state/update.log"
