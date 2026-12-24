<div align="center">

# learnings-for-claude

**Claude Code가 일하기 전에 읽고, 배운 뒤에 적는 지식 저장소**

[설치](#설치) · [작동 방식](#작동-방식) · [MCP 서버](#mcp-서버) · [팀 모드](#팀-모드-postgresql) · [한계](#한계)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![PyPI](https://img.shields.io/pypi/v/claude-library-mcp)](https://pypi.org/project/claude-library-mcp/)

[English](README.md) | **한국어**

</div>

Claude Code는 세션이 끝나면 전부 잊어요. 이상한 API 문제를 같이 풀어도 다음 주에 같은 곳에서 또 막혀요. 고친 코드는 남지만 거기서 배운 것은 남지 않아요.

이 프로젝트는 배운 것을 남겨요. 마크다운 파일 폴더, Claude Code 훅(정해진 순간에 실행되는 스크립트), 검색 서버로 이루어져 있어요. 저장소 이름은 `ai-knowledge`이고, 스크립트와 문서에서는 프로젝트 이름인 `learnings-for-claude`를 써요.

- **배운 것은 필요할 때 찾아요.** Claude가 MCP(AI가 바깥 도구를 부르는 규약)로 폴더를 검색해요.
- **정한 것은 알아서 들어와요.** 프로젝트를 열면 거기서 이미 정한 내용이 새 세션에 들어가요.
- **기록은 대부분 자동이에요.** 대화에서 교정이나 원인 발견을 알아채면 Claude에게 적으라고 시켜요.
- **전부 평범한 파일이에요.** 직접 읽고 고치고 git으로 관리할 수 있어요. 데이터베이스는 없어도 돼요.

## 작동 방식

```mermaid
flowchart LR
  S[작업 세션] -- 교정·원인 발견 --> R[백그라운드 점검]
  R --> K[library/ 배운 것]
  R --> D[decisions/ 프로젝트별 결정]
  K -- 필요할 때 검색 --> N[다음 세션]
  D -- 시작할 때 자동으로 --> N
```

배운 것과 정한 것은 쓰임이 달라서 따로 둬요. 누구의 프로젝트에서나 참이면 **지식**이고, Claude가 찾아봐요. 우리가 고른 것이면 **결정**이고, 묻지 않아도 알려 줘요.

| 순간 | 하는 일 |
|---|---|
| 세션 시작 | 이 저장소의 결정과 공통 결정을 8,000바이트 안에서 넣어요 |
| 답변 20번마다 | 새로 늘어난 대화에 남길 것이 있는지 확인해요 |
| 대화 압축 직전 | 발췌를 따로 보관해 다음 점검 때 볼 수 있게 해요 |
| 대화 압축 뒤, 세션 종료 | 지식 폴더가 git 저장소면 커밋하고 푸시해요. 켜 두었다면 바뀐 지식을 Notion에도 복사해요 |

## 볼 만한 부분

### 볼 것이 있을 때만 점검해요

답변마다 점검 에이전트를 띄우면 토큰이 낭비돼요. [저장 점검 훅](hooks/library-save-check.sh)은 먼저 모델 없이 걸러요. 지난 점검 뒤에 늘어난 글만 뽑고, 사람이 쓴 글이 40자 이상인지 보고, 교정·결정·원인 발견의 흔적을 찾아요. 셋을 통과했을 때만 에이전트 하나를 띄우라고 해요.

### 글 모양이 바뀌어도 검색이 깨지지 않아요

예전에는 목차 파일을 정규식으로 해석했어요. 목차 모양이 바뀌자 검색 결과가 0건이 됐어요. 지금 [서버](mcp-server/server.py)는 문서마다 붙은 머리말로 색인을 만들고, 목차는 사람이 읽는 용도로만 남겼어요.

[순위 계산](mcp-server/kb/relevance.py)은 제목, 설명, 태그, 경로, 본문에 다른 무게를 주고 드문 단어를 더 쳐요. 붙여 쓴 말을 나누고 한국어 조사를 떼서 말끝이 달라도 찾아요. `deprecated`로 표시한 문서는 결과에서 빼요.

### 권한은 데이터베이스가 지켜요

팀 모드의 접근 규칙은 앱 코드가 아니라 PostgreSQL의 행 단위 보안에 있어요. 신원은 데이터베이스 로그인에서 바로 가져와서, [세션 변수를 바꿔도 다른 사람이 될 수 없어요](mcp-server/kb/migrations/002_rls.sql). [Claude가 저장하는 글](mcp-server/kb/store.py)은 비밀값이 섞였는지 먼저 검사하고(직접 실행하는 일괄 가져오기는 검사하지 않아요), 옛 버전을 고친 글은 새 글을 덮어쓰는 대신 거절해요.

### 실패한 실험도 공개해요

관련 지식을 모든 질문에 자동으로 붙이면 어떨까요? 재 보니 아직은 안 돼요. 질문 40개로 시험했을 때 더 엄격한 기준은 무관한 주입을 38건 중 14건에서 0건으로 줄였지만, 꼭 붙어야 할 2건도 모두 놓쳤어요. [결과 파일](mcp-server/kb/eval/results.md)은 "목표 미달성"으로 시작하고, 이 기능은 기본으로 꺼져 있어요.

## 설치

`git`, `python3`, `jq`, [`uvx`](https://docs.astral.sh/uv/)가 필요해요.

```bash
git clone https://github.com/kangraemin/ai-knowledge.git
cd ai-knowledge
bash install.sh
```

꼭 먼저 내려받아 주세요. 설치기가 자기 폴더에서 훅 파일을 복사하기 때문에, 처음 설치할 때 `curl`로 바로 실행하면 실패해요.

설치기는 언어(한국어·영어), 보관 방식, Notion 연동, 프로젝트가 모인 폴더(건너뛸 수 있어요)를 물어봐요. 그다음 이렇게 준비해요.

- 지식 폴더 `~/claude-library/`
- `~/.claude/settings.json`에 훅과 MCP 서버 등록. 이 파일은 먼저 직접 복사해 두세요. 설치기가 만드는 `.bak`은 설치 도중 다시 쓰여서 새 훅이 이미 들어 있을 수 있어요
- `~/.claude/CLAUDE.md`에 표시로 감싼 규칙 블록. 표시 밖의 글은 건드리지 않아요
- `session-review`, `update-learnings`, `code-lesson` 스킬

보관은 로컬 파일만 쓰거나, 여러 기기에서 쓰려면 별도 비공개 git 저장소를 고르세요. 메뉴에 "`~/.claude` repo에 포함"이 나올 수도 있는데, 지식 폴더가 그 바깥에 있어서 실제로는 추적되지 않아요.

### 업데이트와 제거

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kangraemin/ai-knowledge/main/update.sh)
bash <(curl -fsSL https://raw.githubusercontent.com/kangraemin/ai-knowledge/main/uninstall.sh)
```

새 버전은 알려 주기만 하고, `LEARNINGS_AUTO_UPDATE=1`일 때만 자동으로 적용해요. 제거해도 `~/claude-library/`는 남아요.

## MCP 서버

서버는 PyPI에 [`claude-library-mcp`](https://pypi.org/project/claude-library-mcp/)로 올라가 있어요(Python 3.11 이상). 설치기는 `~/.claude/settings.json`에 등록하는데, Claude Code의 [MCP 문서](https://code.claude.com/docs/en/mcp)는 모든 프로젝트에서 쓰는 서버를 `~/.claude.json`에 둬요. `/mcp`에 `claude-library`가 안 보이면 `~/.claude.json`에 이렇게 넣으세요.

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

| 도구 | 하는 일 |
|---|---|
| `library_search` | 지식을 찾고, 관련 결정과 예전에 한 지시도 함께 보여 줘요 |
| `library_read`, `library_list` | 문서 하나 또는 전체 목차를 열어요 |
| `decision_list`, `decision_search`, `decision_read` | 결정을 같은 방식으로 봐요 |
| `instruction_search` | 지난 세션에서 내가 입력한 말을 찾아요. 색인은 내 컴퓨터에만 있어요 |
| `library_write`, `library_relate`, `library_promote` | 쓰기 도구. 팀 모드에서만 돼요 |

## 설정

| 변수 | 효과 |
|---|---|
| `LIBRARY_ROOT` | 지식 폴더 위치 |
| `LIBRARY_BACKEND` | `files`(기본) 또는 `postgres` |
| `LIBRARY_USAGE_LOG` | `off`, `aggregate`(기본, 글 대신 해시와 길이만 저장), `full` |
| `LIBRARY_INSTRUCTIONS=off` | 지난 입력 검색 끄기 |
| `LIBRARY_TRIGGER=1` | 셸 명령이 실패하면 자동으로 검색하고, 새 지식이 기존 것과 겹치는지 확인 |
| `LIBRARY_AUTOINJECT=1` | 질문마다 찾아 붙이는 실험 기능 켜기 |
| `DECISION_INJECT_BYTES` | 세션 시작 때 넣는 결정의 크기 상한 |

`LIBRARY_TRIGGER`와 `LIBRARY_AUTOINJECT`는 어떤 훅을 설치할지 정하는 값이라 `install.sh`나 `update.sh`를 실행할 때 넣어야 해요. 예: `LIBRARY_TRIGGER=1 bash install.sh`

두 스크립트는 `--profile user|maintainer`, `--branch <이름>`을 받아요. maintainer는 원문을 기록하고 실패 시 자동 검색을 켜요.

## 팀 모드 (PostgreSQL)

여러 사람이 개인·팀·저장소 범위로 나눠 한 지식 저장소를 써요. 검색은 단어 일치와 선택 기능인 임베딩(뜻이 비슷한 글 찾기)을 합쳐요. 로컬 데이터베이스(PostgreSQL 17, pgvector, pg_bigm)는 포함된 Compose 파일로 띄워요.

```bash
uv tool install './mcp-server[postgres]'
export POSTGRES_PASSWORD='choose-one'
docker compose up -d --build
export LIBRARY_DATABASE_URL="postgresql://postgres:$POSTGRES_PASSWORD@127.0.0.1:54329/kb_dev"
claude-library-kb migrate
```

그다음 사람마다 로그인을 만들어요. MCP 서버를 관리자 계정으로 연결하지 마세요. 순서는 [docs/postgres.md](docs/postgres.md)에 있어요.

## 문서 쓰는 법

파일 이름에 배운 내용이 보여야 해요. `discovery.md`가 아니라 `ar1-lag-is-dominant-signal.md`처럼요. [Claude에게 주는 규칙](templates/claude-rules.md)은 [Open Knowledge Format](https://github.com/GoogleCloudPlatform/open-knowledge-format) 머리말을 쓰라고 하고, 필수 항목은 `type`뿐이에요. 이름 짓기와 기록 기준은 [GUIDE.md](GUIDE.md)에 있는데, 거기 실린 머리말 예시는 아직 옛 방식이에요. 분류는 [TAXONOMY.md](TAXONOMY.md), 목차 생성기와 검사기는 [scripts/okf](scripts/okf/README.md)를 보세요.

## Notion 연동 (선택)

설치할 때 연동을 고르고 Notion 통합 토큰과 페이지 ID를 넣으면 데이터베이스를 만들어요. 그 뒤로는 세션 종료 훅이 바뀐 지식을 복사하는데, 지식 폴더가 git 저장소일 때만 움직여요. 기존 파일은 이렇게 옮겨요.

```bash
~/.claude/scripts/notion-library-migrate.sh --dry-run
~/.claude/scripts/notion-library-migrate.sh
```

## 테스트

[tests/install.bats](tests/install.bats)에 설치·업데이트·훅을 다루는 셸 테스트 124개, [mcp-server/tests](mcp-server/tests)에 파이썬 테스트 함수 129개가 있어요. PostgreSQL 테스트는 `KB_TEST_DATABASE_URL`이 없으면 건너뛰어요.

## 한계

- 저장 점검은 주로 한국어 표현을 찾아요. 영어 대화에서는 "root cause" 정도에만 반응하니 `/session-review`를 직접 실행하세요.
- 훅 메시지, 작성 가이드, PostgreSQL 문서는 한국어예요.
- 검색 품질은 작고 비공개인 표본으로 쟀어요. 믿고 쓰기 전에 [결과](mcp-server/kb/eval/results.md)를 읽어 보세요.
- 무엇을 적을지는 Claude가 정해요. 메모를 정리하듯 가끔 직접 살펴보세요.

## 라이선스

[MIT](LICENSE)
