#!/bin/bash
# Runs a command on a GitHub-hosted Mac, at the root of this checkout's last commit:
#   blood/ci/mac-run.sh [--detach] LANE 'COMMAND'
#   blood/ci/mac-run.sh [--detach] --journeys LANE CLASS/test…
#   blood/ci/mac-run.sh --wait RUN_ID
# It pushes the commit to blood/LANE in the public Inkling repository, and a request to mac/LANE in
# tobygodat/apple-cloud, whose mac.yml (branch mac-runner) runs it. The code, the command, the log and
# whatever the command leaves in $OUT are public for three days. Results land in blood/out/mac-run/RUN_ID.
# --journeys builds the phone app once and shares the journeys over four Macs (journeys.yml, lane
# journeys/LANE). Give it every journey you want in one request: its results are in out-1 to out-4.
set -euo pipefail
root=$(git rev-parse --show-toplevel)
builder=tobygodat/apple-cloud
collect() {
  local state fails=0
  until [[ ${state:-} == completed ]]; do
    if state=$(gh run view "$1" -R $builder --json status --jq .status); then fails=0; else ((++fails < 10)); fi
    [[ $state == completed ]] || sleep 20
  done
  local into="$root/blood/out/mac-run/$1"
  rm -rf "$into"
  gh run download "$1" -R $builder -n out -D "$into" 2>/dev/null || gh run download "$1" -R $builder -p 'out-*' -D "$into" || gh run view "$1" -R $builder --log-failed | tail -60
  echo "$into"
  [[ $(gh run view "$1" -R $builder --json conclusion --jq .conclusion) == success ]]
}
if [[ ${1:-} == --wait ]]; then collect "$2"; exit; fi
detach=
if [[ ${1:-} == --detach ]]; then detach=1; shift; fi
kind=mac
if [[ ${1:-} == --journeys ]]; then kind=journeys; shift; fi
[[ $# -ge 2 && $1 =~ ^[a-z0-9-]+$ && ($kind == journeys || $# == 2) ]] || { sed -n 2,11p "$0"; exit 2; }
[[ -z $(git -C "$root" status --porcelain) ]] || { echo 'Commit your changes first: the Mac runs the last commit.' >&2; exit 2; }
revision=$(git -C "$root" rev-parse HEAD)
git -C "$root" push -q --force origin "HEAD:refs/heads/blood/$1"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
git clone -q --depth 1 --branch mac-runner "https://github.com/$builder" "$temp"
if [[ $kind == journeys ]]; then
  jq -n --arg revision "$revision" '{source: "tobygodat/inkling", $revision, journeys: $ARGS.positional}' --args "${@:2}" > "$temp/request.json"
else
  jq -n --arg revision "$revision" --arg command "$2" '{source: "tobygodat/inkling", $revision, $command}' > "$temp/request.json"
fi
git -C "$temp" add request.json
git -C "$temp" -c user.name=inkling -c user.email=noreply@anthropic.com commit -q -m "${revision:0:8}"
git -C "$temp" push -q --force origin "HEAD:refs/heads/$kind/$1"
request=$(git -C "$temp" rev-parse HEAD)
run=
for _ in {1..30}; do
  run=$(gh run list -R $builder --commit "$request" --json databaseId --jq '.[0].databaseId // empty')
  [[ -z $run ]] || break
  sleep 4
done
[[ -n $run ]] || { echo 'GitHub did not start a run.' >&2; exit 1; }
echo "https://github.com/$builder/actions/runs/$run"
[[ -n $detach ]] || collect "$run"
