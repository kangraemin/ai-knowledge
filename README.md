<div align="center">

# learnings-for-claude

**A knowledge base that Claude Code reads before it works and writes to after it learns.**

[Install](#install) · [How it works](#how-it-works) · [MCP server](#mcp-server) · [Team mode](#team-mode-postgresql) · [Limits](#limits)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![PyPI](https://img.shields.io/pypi/v/claude-library-mcp)](https://pypi.org/project/claude-library-mcp/)

**English** | [한국어](README.ko.md)

</div>

Claude Code forgets everything when a session ends. You debug an odd API together, and next week it hits the same wall. The fix stays in your code, but the lesson does not.

This project keeps the lesson. It is a folder of Markdown files, a set of Claude Code hooks (scripts that run at fixed moments) and a search server. The repository is called `ai-knowledge`; the scripts and docs use the project's name, `learnings-for-claude`.

- **Lessons are found when needed.** Claude searches the folder through MCP, the protocol that lets it call outside tools.
- **Decisions arrive on their own.** When you open a project, what you already decided there is placed in the new session.
- **Writing is mostly automatic.** A hook notices corrections and root causes in the conversation and asks Claude to record them.
- **It is all plain files.** Read them, edit them, keep them in git. No database is needed.

## How it works

```mermaid
flowchart LR
  S[Working session] -- correction or root cause --> R[Background review]
  R --> K[library/ lessons]
  R --> D[decisions/ per project]
  K -- searched on demand --> N[Next session]
  D -- added at session start --> N
```

Knowledge and decisions are stored apart because they are used differently. If it is true in anyone's project, it is **knowledge**, and Claude looks it up. If it is something *you* chose, it is a **decision**, and Claude is told without asking.

| Moment | What runs |
|---|---|
| Session starts | Adds decisions for this repository plus the global ones, within an 8,000-byte limit |
| Every 20th reply | Checks the new part of the conversation for something worth saving |
| Before context is compacted | Sets aside an excerpt, so the next check can still review it |
| After compaction, and when the session ends | If the library is a git repository, commits and pushes it, then copies the changed lessons to Notion if enabled |

## Interesting parts

### Reviewing only when there is something to review

Starting a review agent after every reply wastes tokens. [The save check](hooks/library-save-check.sh) first runs cheap, model-free tests: take only the text added since the last review, require at least 40 characters from the human, and look for signs of a correction, a decision or a root cause. Only then does it ask Claude to start one background agent.

### Search that cannot be broken by formatting

An earlier version parsed the index pages with regular expressions. When their formatting changed, search returned nothing. [The server](mcp-server/server.py) now builds its index from each document's own metadata, and index pages are only for people to read.

[Ranking](mcp-server/kb/relevance.py) weighs title, description, tags, path and body differently, favours rare words, splits compound words and removes Korean particles so that inflected words still match. Documents marked `deprecated` are left out of the results.

### Permissions enforced by the database

In team mode, access rules live in PostgreSQL row-level security rather than in application code. Identity comes from the database login itself, so [setting a session variable cannot make you someone else](mcp-server/kb/migrations/002_rls.sql). [What Claude writes](mcp-server/kb/store.py) is scanned for secrets first (a bulk import you run yourself is not), and an edit based on an old version is rejected instead of silently overwriting newer work.

### A failed experiment, published

Could relevant lessons be added to every prompt automatically? We measured it, and the answer so far is no. On a 40-prompt test set, a stricter gate cut irrelevant additions from 14 of 38 to 0 of 38, but it also dropped both prompts that should have matched. [The results file](mcp-server/kb/eval/results.md) opens with "goal not met", and the feature is off by default.

## Install

You need `git`, `python3`, `jq` and [`uvx`](https://docs.astral.sh/uv/).

```bash
git clone https://github.com/kangraemin/ai-knowledge.git
cd ai-knowledge
bash install.sh
```

Clone first: the installer copies hook files from its own folder, so piping it from `curl` does not work on a clean machine.

The installer asks for a language (Korean or English), how to store the library, whether to sync to Notion, and, if you like, which folder holds your projects. It then sets up:

- the library in `~/claude-library/`
- hooks in `~/.claude/settings.json` and the MCP server in `~/.claude.json`. The files as they were before the install are kept next to them as `.bak`
- a marked block of rules in `~/.claude/CLAUDE.md`; text outside the markers is left alone
- the `session-review`, `update-learnings` and `code-lesson` skills

For storage, choose local files only, or a separate private git repository if you want the library on several machines. The menu may also offer "include in the `~/.claude` repo", but the library sits outside that folder, so that choice does not track it.

### Update and uninstall

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kangraemin/ai-knowledge/main/update.sh)
bash <(curl -fsSL https://raw.githubusercontent.com/kangraemin/ai-knowledge/main/uninstall.sh)
```

Updates are announced, not applied, unless you set `LEARNINGS_AUTO_UPDATE=1`. Uninstalling keeps your `~/claude-library/`.

## MCP server

The server is published on PyPI as [`claude-library-mcp`](https://pypi.org/project/claude-library-mcp/) (Python 3.11 or newer). The installer registers it in `~/.claude.json`, as the [MCP docs](https://code.claude.com/docs/en/mcp) describe. An entry that an earlier install put only in `~/.claude/settings.json` is copied there on the next install or update. To add it by hand, put this in `~/.claude.json`:

```json
{
  "mcpServers": {
    "claude-library": {
      "command": "uvx",
      "args": ["--with", "mcp<2", "claude-library-mcp@latest"],
      "env": { "LIBRARY_ROOT": "/path/to/claude-library" }
    }
  }
}
```

| Tool | What it does |
|---|---|
| `library_search` | Searches lessons, and also shows related decisions and past instructions |
| `library_read`, `library_list` | Opens one document, or the whole index |
| `decision_list`, `decision_search`, `decision_read` | The same for decisions |
| `instruction_search` | Finds what you typed in past sessions; the index stays on your machine |
| `library_write`, `library_relate`, `library_promote` | Write tools, team mode only |

## Settings

| Variable | Effect |
|---|---|
| `LIBRARY_ROOT` | Library location |
| `LIBRARY_BACKEND` | `files` (default) or `postgres` |
| `LIBRARY_USAGE_LOG` | `off`, `aggregate` (default; stores a hash and length instead of your text) or `full` |
| `LIBRARY_INSTRUCTIONS=off` | Turns off search over your past messages |
| `LIBRARY_TRIGGER=1` | Searches automatically when a shell command fails, and checks new lessons for duplicates |
| `LIBRARY_AUTOINJECT=1` | Turns on the experimental per-prompt lookup |
| `DECISION_INJECT_BYTES` | Size limit for decisions added at session start |

`LIBRARY_TRIGGER` and `LIBRARY_AUTOINJECT` decide which hooks get installed, so set them when you run `install.sh` or `update.sh`, for example `LIBRARY_TRIGGER=1 bash install.sh`.

Both scripts accept `--profile user|maintainer` and `--branch <name>`. The maintainer profile logs full text and enables the failure trigger.

## Team mode (PostgreSQL)

Several people can share one library with personal, team and repository scopes. Search combines keyword and optional embedding results. A local database (PostgreSQL 17 with pgvector and pg_bigm) starts from the included Compose file:

```bash
uv tool install './mcp-server[postgres]'
export POSTGRES_PASSWORD='choose-one'
docker compose up -d --build
export LIBRARY_DATABASE_URL="postgresql://postgres:$POSTGRES_PASSWORD@127.0.0.1:54329/kb_dev"
claude-library-kb migrate
```

Then create a login per person; do not connect the MCP server as the database admin. Steps are in [docs/postgres.md](docs/postgres.md) (Korean).

## Writing a lesson

A file name should say what was learned: `ar1-lag-is-dominant-signal.md`, not `discovery.md`. The [rules given to Claude](templates/claude-rules.md) ask for a short metadata block in the [Open Knowledge Format](https://github.com/GoogleCloudPlatform/open-knowledge-format), where only `type` is required. [GUIDE.md](GUIDE.md) covers naming and what is worth recording, though its sample header still shows an older style. [TAXONOMY.md](TAXONOMY.md) lists the categories, and [scripts/okf](scripts/okf/README.md) has the index generator and a checker.

## Notion mirror (optional)

Say yes during installation and provide a Notion integration token and a page ID. The installer creates a database, and the session-end hook copies changed lessons there. That hook only acts when the library is a git repository. To move existing files:

```bash
~/.claude/scripts/notion-library-migrate.sh --dry-run
~/.claude/scripts/notion-library-migrate.sh
```

## Tests

The repository has 126 shell cases for the installer, updater and hooks in [tests/install.bats](tests/install.bats) and 131 Python test functions in [mcp-server/tests](mcp-server/tests). The PostgreSQL tests are skipped unless `KB_TEST_DATABASE_URL` is set.

## Limits

- The save check looks mostly for Korean phrases. In English conversations it reacts to "root cause" and little else, so run `/session-review` yourself.
- Hook messages, the writing guide and the PostgreSQL docs are in Korean.
- Search quality was measured on small, private samples. Read the [results](mcp-server/kb/eval/results.md) before relying on it.
- Claude decides what to write. Review the files now and then, as you would any notes.

## License

[MIT](LICENSE)
