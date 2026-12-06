# Workflow

A Claude Code plugin that keeps parallel sessions in one git repo out of each
other's files and ports, and keeps their checks from swamping the machine. Run a few sessions at once, in the main checkout or
in worktrees, and each one knows what the others are changing.

It is five hooks, a tool, a startup script, three skills, two agents and some
files in `.git`. There are no
timers and no server, and every hook lets the call through if it breaks, so a
bad check never stops your work.

## Install

```
claude plugin marketplace add shanep/claude-plugins
claude plugin install workflow@shanep
```

## What it does

- **Checks the repo at startup.** When a session starts, a script checks in
  the background that the repo is healthy at head and set up for an agent:
  no half done rebase or merge, the default branch level with origin, no
  branch with work that never landed, CI green on head (or the repo's own
  check command passing at origin's head when there is no CI), git hooks that
  actually run, and a check command an agent can find. It also checks
  accessibility: images with no alt text and HTML pages with no `lang` in
  the tracked docs and web files, and web pages that no accessibility
  checker (axe, pa11y, Lighthouse, html-proofer or veraPDF) runs on. Claude
  opens its first reply with any problems and offers to fix them. A healthy
  repo says nothing.
- **Tells Claude who else is here.** The first prompt in a session, and any
  prompt after a session starts or stops, gets a note listing the other
  sessions in the repo, what each one is working on (its first prompt) and
  the files it is changing.
- **Pauses the first edit to a file another session is changing.** Claude gets
  the reason and can leave the file alone or make the same edit again, which
  goes through.
- **Says when to rebase.** When commits land on origin's default branch that
  change files this session also changed, the next prompt or Bash result says
  so, once per file, while the conflict is still small.
- **Gives each session its own ports.** Every Bash command gets
  `WORKFLOW_PORT_BASE`, the first of 100 ports no other session has (40000,
  40100 and so on), and `WORKFLOW_SLOT`, the slot number. Point dev servers at
  it and two sessions never fight over port 3000. The first prompt says so.
- **Sets up new worktrees.** A worktree with no `node_modules` gets a
  copy-on-write clone of the main checkout's when the lockfiles match, which
  takes a second or two instead of an install. When they differ, Claude is
  told to install. Claude Code itself copies the files `.worktreeinclude`
  names, like `.env`.
- **Takes turns at checks.** When Claude runs a check (`npm test`,
  `make check`, `tsc`, `pytest`, `cargo test`, `git push`, `land` and the
  like), it first waits for one of a few machine-wide check slots, a third of
  the cores by default. A dozen sessions testing at once pushed the load past
  150 on 10 cores and every one crawled, so taking turns gets each done
  sooner. Set `WORKFLOW_CHECK_SLOTS` to change the limit. A check that waits
  over 10 minutes runs anyway, and Claude hears how long it waited.
- **Keeps the computer awake.** Once a session gets its first prompt, the
  computer does not sleep until that Claude Code process exits, so long work
  and plans finish overnight. The display still turns off. It uses
  `caffeinate` on macOS and `systemd-inhibit` on Linux. Set
  `WORKFLOW_KEEP_AWAKE=0` to turn it off.
- **Audits auto mode.** Every call auto mode's classifier lets through or
  refuses goes in a log, so you can look back at what ran without you.
  `/audit` lists this session's and `/audit all` every session's from the
  last day, and the /boom pane shows the newest few.
- **Checks connectors before work that needs them.** The first prompt says
  which MCP servers and connectors are connected and which are not, and asks
  Claude to check that the ones a plan or long task needs work before it
  starts, and to stop and tell you when one is missing. The /boom pane shows
  the same.
- **Keeps noisy work out of the conversation.** Two skills and two agents
  keep long output from filling Claude's context. `/workflow:quiet-run` runs a
  build or test suite into a log and brings back only the errors.
  `/workflow:dev-server` starts a dev server in the background on the
  session's own port and waits until it answers. The `scout` agent searches
  the repo and reports only what matters, and `ci-watch` waits for a GitHub
  Actions run and reports the result.
- **Runs a plan across sessions.** `/workflow:plan <goal>` reads the repo and
  splits the goal into at most 12 tasks, each with what it depends on and the
  files it will likely change. You click Start, Change or Cancel. On Start each
  task runs as a background session in its own worktree (`claude --bg -w`)
  once the tasks it depends on have landed, and the /boom pane follows them.
  `/workflow:plan stop <plan>` stops one and `/workflow:plan retry <plan>
  <task>` starts a task again.
- **Tracks progress and budget.** Each session works out what it has cost,
  how far through its own task list it is and a rough guess at the time and
  money left, and the /boom pane shows it for every session. `/budget 5` sets
  a $5 budget for the session, `/budget off` clears it and `/budget` says
  where it stands. A plan can give each task a budget too. A session that
  goes past its budget tells you once with a notification, and Claude is
  asked to wrap up. A plan task over budget lands nothing and ends FAILED.

## How it works

Each session writes what it is changing to
`.git/workflow/sessions/<session id>.json`. All worktrees share that folder,
so every session sees every other one. A session counts while its Claude Code
process runs, and a file left by a session that crashed is removed the next
time another session looks.

In a worktree the changed files come from git: everything the branch changed
since it left the default branch, plus untracked files. In the main checkout
every session shares one working tree, so only the files a session edited
count as its own.

Git runs at most every 30 seconds, on a prompt or after a Bash call. Only the
startup check fetches, once per session. Worktrees share their remote branches,
so once any session lands or fetches, the others see it.

Port slots are folders under `~/.claude/workflow/slots/`. A session claims the
lowest free one with `mkdir`, which only one session can win, and a slot whose
Claude Code process has exited is taken back by the next session that needs
one. `scripts/slot.sh` and `scripts/clone.sh` do the work.

A check slot is held by a small `scripts/turn.sh` process that the hook
starts before the command and kills once it is done. The command itself is
never changed, so your permission rules see it as written. The holder also
exits if Claude Code does, so a crash or Esc never leaves a slot taken.

The keep awake holder watches the Claude Code process and exits with it, so
a crash never leaves the computer awake. `scripts/awake.sh` starts one per
process and notes it under `~/.claude/workflow/awake/`, so a reload or
`/clear` does not start a second.

The audit counts a call as auto mode's when the permission check found no
rule or mode that settles it (the point where Claude Code would otherwise ask
you), the session runs in auto mode, and the call then ran. A refusal comes
as its own event. Each session keeps its own file under
`~/.claude/workflow/audit/`, the newest 500 entries, and files older than 30
days are removed. Commands are kept as Claude ran them, so the log holds
whatever the commands held.

The connector list comes from `claude mcp list`, which takes a few seconds,
so `scripts/connectors.sh` runs it in the background at most every 10
minutes and leaves it in `.git/workflow/connectors.txt` for every session in
the repo. A session reads it when it looks, so the very first session in a
repo hears about connectors on a later prompt.

A plan is a folder under `.git/workflow/plans/<plan id>/` with the tasks in
`plan.json`. There is no runner process. A task's session ends by saying
`LANDED <sha>` or `FAILED <reason>`, and when its turn ends the plugin checks
that the commit is on the default branch, writes down how it went and starts
the tasks that just became due. Any other session in the repo also starts
what is due when it looks, in case a session died before it could. A task
starts once, since only one session gets to `mkdir` its marker. A task whose
session ends without either line stays running until you retry it or stop
the plan.

Progress comes from Claude Code's own cost count and from the session's
TaskCreate, TaskUpdate and TodoWrite calls. The guess at what is left takes
the time and money spent since the list was made and scales it by the share
of tasks still open, so it is rough until a few tasks are done. The budget
is checked when a prompt is sent and after each tool call.

## For other plugins

The plugin keeps what it knows in `$.state` under `workflow.repo`: the
checkout, the target branch, this session's files, the other sessions, recent
pauses, the upstream files to rebase on, the port base, how the worktree setup
went, how many check slots are busy, what the startup check found, whether it
keeps the computer awake, what auto mode decided, which connectors work, the newest plans with what
each task cost, and this session's progress and budget.
`types/index.d.ts` has the shape. Copy the `Repo` type into your own contract
instead of listing `workflow` under `dependencies`, since a missing dependency
turns your whole plugin off. The `/boom` pane in
[drboom](https://github.com/shanep/claude-DrBOOM) does this.

## Checks

```
npm run check
git config core.hooksPath .githooks
```

The second command runs the checks before every push. They validate the JSON,
run shellcheck and the script tests, and where Claude Code is installed,
validate the plugin itself.
