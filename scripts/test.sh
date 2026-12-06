#!/bin/sh
# Test slot.sh, clone.sh, turn.sh, awake.sh, connectors.sh and a11y.sh in a scratch folder. Run by check.sh.
set -u

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok: $1"
    else
        echo "FAIL: $1: expected '$3', got '$2'"
        failed=1
    fi
}

# A pid that has exited.
dead=$(sh -c 'echo $$')
slots="$work/slots"
expect "a first claim gets slot 0" "$(sh "$here/slot.sh" "$slots" "$$")" 0
expect "the same pid keeps its slot" "$(sh "$here/slot.sh" "$slots" "$$")" 0
sleep 60 &
live=$!
expect "another live pid gets the next slot" "$(sh "$here/slot.sh" "$slots" "$live")" 1
kill "$live"
wait "$live" 2>/dev/null
expect "a slot whose owner exited is taken back" "$(sh "$here/slot.sh" "$slots" "$dead")" 1
expect "the taken back slot names its new owner" "$(cat "$slots/slot-1/pid")" "$dead"

main="$work/main"
wt="$work/wt"
mkdir -p "$main/node_modules/pkg/.bin" "$wt"
echo hi >"$main/node_modules/pkg/index.js"
echo lock >"$main/package-lock.json"
echo other >"$wt/package-lock.json"
expect "a lockfile that differs is reported" "$(sh "$here/clone.sh" "$main" "$wt")" differs
echo lock >"$wt/package-lock.json"
expect "matching lockfiles clone node_modules" "$(sh "$here/clone.sh" "$main" "$wt")" cloned
expect "the clone holds the files" "$(cat "$wt/node_modules/pkg/index.js")" hi
expect "an existing node_modules is left alone" "$(sh "$here/clone.sh" "$main" "$wt")" ""
rm "$main/package-lock.json" "$wt/package-lock.json"
rm -rf "$wt/node_modules"
expect "no lockfile means nothing to do" "$(sh "$here/clone.sh" "$main" "$wt")" ""
expect "no temporary copy is left behind" "$(find "$wt" -name '.node_modules.workflow-*')" ""

checks="$work/checks"
export WORKFLOW_CHECK_SLOTS=1
sh "$here/turn.sh" "$checks" hold "$$" 60 >"$work/first" &
first=$!
sleep 1
expect "a hold with a free slot waits 0s" "$(cat "$work/first")" 0
expect "a hold takes the only slot" "$(sh "$here/turn.sh" "$checks" count)" "1 1"
sh "$here/turn.sh" "$checks" hold "$$" 60 >"$work/second" &
second=$!
sleep 2
expect "a second hold waits" "$(cat "$work/second")" ""
kill "$first"
wait "$first"
sleep 2
expect "the waiting hold gets the slot once the first is killed" "$(cut -c1 "$work/second" | grep -c '[1-9]')" 1
kill -9 "$second"
wait "$second" 2>/dev/null
expect "a holder killed with -9 does not count as busy" "$(sh "$here/turn.sh" "$checks" count)" "0 1"
sleep 60 &
owner=$!
sh "$here/turn.sh" "$checks" hold "$owner" 60 >"$work/third" &
third=$!
sleep 1
expect "a slot whose holder died is taken back" "$(cat "$work/third")" 0
kill "$owner"
wait "$owner" 2>/dev/null
sleep 2
expect "a hold ends when its owner exits" "$(kill -0 "$third" 2>/dev/null && echo running)" ""
expect "and frees its slot" "$(sh "$here/turn.sh" "$checks" count)" "0 1"
sh "$here/turn.sh" "$checks" hold "$$" 60 >/dev/null &
fourth=$!
sleep 1
expect "a hold that waits too long gives up" "$(sh "$here/turn.sh" "$checks" hold "$$" 1)" none
kill "$fourth"
wait "$fourth"
expect "no tickets are left behind" "$(find "$checks" -name 'ticket-*')" ""
unset WORKFLOW_CHECK_SLOTS

# Only macOS is sure to have a holder, since systemd-inhibit needs logind.
if command -v caffeinate >/dev/null 2>&1; then
    awake="$work/awake"
    sleep 60 &
    owner=$!
    expect "awake.sh holds the computer awake" "$(sh "$here/awake.sh" "$awake" "$owner")" awake
    holder=$(cat "$awake/$owner")
    expect "a second call says awake" "$(sh "$here/awake.sh" "$awake" "$owner")" awake
    expect "and keeps the same holder" "$(cat "$awake/$owner")" "$holder"
    kill "$owner"
    wait "$owner" 2>/dev/null
    sleep 1
    expect "the holder exits with its owner" "$(kill -0 "$holder" 2>/dev/null && echo running)" ""
    sh "$here/awake.sh" "$awake" "$$" >/dev/null
    expect "the dead owner's file is removed" "$([ -e "$awake/$owner" ] && echo left)" ""
fi

cache="$work/connectors/list.txt"
export WORKFLOW_MCP_LIST="echo 'gmail: https://example.com - ok'"
sh "$here/connectors.sh" "$cache" "$work"
expect "connectors.sh writes the list" "$(cat "$cache")" "gmail: https://example.com - ok"
WORKFLOW_MCP_LIST="echo changed" sh "$here/connectors.sh" "$cache" "$work"
expect "a fresh list is kept" "$(cat "$cache")" "gmail: https://example.com - ok"
rm "$cache"
WORKFLOW_MCP_LIST=false sh "$here/connectors.sh" "$cache" "$work"
expect "a failed list writes nothing" "$([ -e "$cache" ] && echo written)" ""
mkdir "$cache.lock"
sh "$here/connectors.sh" "$cache" "$work"
expect "a held lock skips the run" "$([ -e "$cache" ] && echo written)" ""
rmdir "$cache.lock"
sh "$here/connectors.sh" "$cache" "$work"
expect "and the lock is given back" "$([ -e "$cache.lock" ] && echo held)" ""
unset WORKFLOW_MCP_LIST

site="$work/site"
mkdir -p "$site"
(
    cd "$site" || exit 1
    git init -q
    printf '# Docs\n\n![](shot.png)\n![A chart of scores](chart.png)\n' >README.md
    printf '<html lang="en">\n<img src="a.png" alt="">\n<img\n  src="b.png"\n  alt="Logo">\n<img src="c.png">\n</html>\n' >index.html
    printf '<html>\n<p>No language</p>\n</html>\n' >nolang.html
    printf 'export const A = (p) => <img {...p} />;\n' >a.jsx
    printf '<img src="untracked.png">\n' >untracked.html
    git add README.md index.html nolang.html a.jsx
)
found=$(cd "$site" && sh "$here/a11y.sh" | LC_ALL=C sort)
expect "a11y.sh finds images with no alt, pages with no lang and no checker" "$found" "alt README.md:3
alt index.html:6
lang nolang.html
nocheck"
mkdir -p "$site/.github/workflows"
echo "run: npx pa11y-ci" >"$site/.github/workflows/a11y.yml"
(cd "$site" && git add .github/workflows/a11y.yml)
expect "a checker in CI clears nocheck" "$(cd "$site" && sh "$here/a11y.sh" | grep -c nocheck)" 0
empty="$work/empty"
mkdir -p "$empty"
(cd "$empty" && git init -q)
expect "a repo with no docs or pages has nothing to report" "$(cd "$empty" && sh "$here/a11y.sh")" ""

# Things that look like problems but are not, and file names perl's magic
# open would run or truncate.
tricky="$work/tricky"
mkdir -p "$tricky"
(
    cd "$tricky" || exit 1
    git init -q
    # shellcheck disable=SC2016 # the backticks are Markdown, not commands
    printf 'Every `<img>` needs alt text, and `![](x)` is wrong.\n\n```html\n<img src="x.png">\n![](y.png)\n```\n' >README.md
    printf 'export const A = () => <img src={a} onError={() => hide()} alt="Logo" />;\n' >arrow.jsx
    printf '<html lang="en">\n<img src="d.png" data-alt="no">\n<img-comparison-slider></img-comparison-slider>\n</html>\n' >data.html
    printf 'keep\n' >victim.md
    printf '![](z.png)\n' >'>victim.md'
    printf 'x\n' >'|touch pwned;.md'
    printf '<html lang="en"></html>\n' >'my page.html'
    printf '<img {src} {alt} />\n<img src={s} alt={a} />\n' >short.svelte
    printf '<template><img v-bind="attrs"></template>\n' >bind.vue
    printf '<!-- <img src="old.png"> -->\n<!--\n<img src="older.png">\n-->\n' >comment.md
    # shellcheck disable=SC2016 # the backticks are Markdown, not commands
    printf '```\r\n<img src="crlf.png">\r\n```\r\n' >crlf.md
    printf '<img src="b.png" alt>\n<img [alt]="name" src="c.png">\n<img [attr.alt]="n">\n' >bare.html
    printf '![](dash.png)\n' >'-notes.md'
    printf 'x\n' >'-esystem(q(touch pwned2));#.md'
    mkdir -p web
    printf '{"scripts": {"a11y": "pa11y-ci"}}\n' >web/package.json
    git add -A
)
found=$(cd "$tricky" && sh "$here/a11y.sh" | LC_ALL=C sort)
expect "a11y.sh skips code, comments, shorthand, spreads and custom elements, and catches data-alt" "$found" "alt -notes.md:1
alt >victim.md:1
alt data.html:2"
expect "a file named >victim.md does not empty victim.md" "$(cat "$tricky/victim.md")" keep
expect "a file named |touch pwned;.md runs nothing" "$([ -e "$tricky/pwned" ] && echo ran)" ""
expect "a file named -esystem(...).md runs nothing" "$([ -e "$tricky/pwned2" ] && echo ran)" ""

exit "$failed"
