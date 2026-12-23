#!/usr/bin/env bash
# Deploy f-anime on mf-asus: pull the latest commit of main, build it here, restart.
#
#   ~/anistream/deploy.sh            stop if a download is running or queued
#   ~/anistream/deploy.sh --force    deploy anyway (the queue is lost)
#
# From the Mac, after pushing to main:
#   ssh mf@192.168.0.42 '~/anistream/deploy.sh'
set -euo pipefail

URL=${FANIME_URL:-http://127.0.0.1:3002}
BIN=$HOME/.local/bin/anistream
UNIT=$HOME/.config/systemd/user/anistream.service
export PATH="$HOME/.local/bin:$PATH"

say() { printf '==> %s\n' "$*"; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

check_queue() {
    [[ $FORCE == --force ]] && return
    systemctl --user is-active --quiet anistream || return 0
    local busy
    busy=$(curl -fsS -m 10 "$URL/api/downloads" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print(bool(d["active"]) + len(d["queue"]))') ||
        die "cannot read the download queue. Use --force to deploy anyway."
    (( busy == 0 )) || die "$busy download(s) running or queued. Wait, or use --force."
}

answers() {
    for _ in {1..20}; do
        sleep 1
        curl -fsS -m 3 -o /dev/null "$URL/" 2>/dev/null && return
    done
    return 1
}

pull() {
    [[ $(uname) == Linux ]] || die "run this on mf-asus, not here"
    [[ -z $(git status --porcelain) ]] || die "~/anistream has local changes: $(git status --short)"
    check_queue
    say "Pulling the latest commit of main"
    git fetch --quiet --depth 1 origin main
    git reset --quiet --hard FETCH_HEAD
    git log -1 --format='    %h %s'
}

build() {
    say "Building"
    go vet .
    go build -trimpath -o "$BIN.new" .
}

install_and_restart() {
    check_queue # a download may have started during the build
    say "Restarting f-anime"
    if ! cmp -s anistream.service "$UNIT"; then
        cp anistream.service "$UNIT"
        systemctl --user daemon-reload
    fi
    [[ -f $BIN ]] && cp -p "$BIN" "$BIN.prev"
    # Rename into place: a running binary cannot be overwritten.
    mv -f "$BIN.new" "$BIN"
    systemctl --user restart anistream
    if answers; then
        say "Deployed. f-anime is answering at $URL"
        return
    fi
    journalctl --user -u anistream -n 20 --no-pager >&2
    [[ -f $BIN.prev ]] || die "f-anime did not come back"
    mv -f "$BIN.prev" "$BIN"
    systemctl --user restart anistream
    die "f-anime did not come back, so the previous binary was restored"
}

cd "$(dirname "$(readlink -f "$0")")"
FORCE=${1:-}
[[ -z $FORCE || $FORCE == --force ]] || die "unknown option $FORCE"
# After pulling, start again so the newest version of this script does the rest.
if [[ -z ${FANIME_PULLED:-} ]]; then
    pull
    FANIME_PULLED=1 exec ./deploy.sh "$@"
fi
build
install_and_restart
