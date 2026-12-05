#!/usr/bin/env bash
set -euo pipefail

program=$(realpath -- "${1:-src/octopower}")
work=$(mktemp -d)
server=
cleanup() {
    if [[ -n $server ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT

export HOME="$work/home" GIT_CONFIG_NOSYSTEM=1 GIT_SSH_COMMAND=false
export GIT_AUTHOR_NAME='OctoPower Test' GIT_AUTHOR_EMAIL=octopower@example.invalid
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
fixture_id=06f8eada-d59b-441c-b287-0aea1793da5a
raw="$work/http/api/v1/repos/example/powers/raw"
mkdir -p "$HOME" "$raw" "$work/output"
jq -n --arg id "$fixture_id" \
    '{($id): {namespace:"Example\\Powers",name:"Greeting",settings:"power.json",code:"power.php"}}' >"$raw/super-powers.json"
printf '%s\n' '{"extends":0,"head":""}' >"$raw/power.json"
cat >"$raw/power.php" <<'PHP'
<?php
namespace Example\Powers;

final class Greeting {}
PHP

python3 - "$work" <<'PYTHON' &
import functools
import http.server
import pathlib
import sys

workspace = pathlib.Path(sys.argv[1])
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=workspace / "http")
with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
    (workspace / "port").write_text(str(server.server_port))
    server.serve_forever()
PYTHON
server=$!
for _ in {1..40}; do
    [[ ! -s $work/port ]] || break
    sleep 0.1
done
api="http://127.0.0.1:$(<"$work/port")/api/v1"
jq -n --arg api "$api" --arg id "$fixture_id" '{
    global:{api:$api,url:"example.invalid",token:"fixture"},
    package:{name:"example/library",code_name:"octopower_fixture",description:"Local fixture",
        php:"^8.1",version:"1.0.0",license:"GPL-2.0-or-later"},
    repository:{owner:"example",repo:"library"},
    repositories:[{owner:"example",repo:"powers"}],
    powers:[$id]
}' >"$work/project.json"

cd -- "$work"
bash "$program" --dry-run --config="$work/project.json" --main-dir="$work/output"
result="$work/output/git/library"
cmp "$raw/power.php" "$result/src/Example/Powers/Greeting.php"
jq -e '.name == "example/library" and .autoload["psr-4"]["Example\\Powers\\"] != null' "$result/composer.json"
test "$(git -C "$result" tag --list)" = 1.0.0
