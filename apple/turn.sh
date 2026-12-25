# Sourced by the scripts that run tests on a Simulator, so one of them runs at a time on this Mac.
# Several at once have pushed its load average past 900, which kills test runners and spoils timings.
#
#   take_turn    waits until no other Simulator run holds the lock, and takes it
#   end_turn     lets the next one go
#
# Build before taking a turn. Start what runs during one with 9>&-, or a process it leaves behind
# keeps the turn. Agents also take the lock by hand, as `lockf -k /tmp/inkling-heavy.lock <command>`,
# so a script run that way already has its turn.
turn_lock=/tmp/inkling-heavy.lock

take_turn() {
  local pid=$$
  while [ "${pid:-0}" -gt 1 ]; do
    if [ "$(basename "$(ps -o comm= -p "$pid")")" = lockf ] && ps -o command= -p "$pid" | grep -qF "$turn_lock"; then return; fi
    pid=$(ps -o ppid= -p "$pid" | tr -d ' ')
  done
  exec 9>>"$turn_lock"
  if ! lockf -s -t 0 9; then
    echo "waiting for another Simulator run to finish"
    lockf 9
  fi
}

end_turn() { exec 9>&-; }
