#!/bin/bash
set -e

# 브랜치 설정: 명시 옵션은 저장하고 환경변수는 실행 시에만 우선한다.
BRANCH_FILE="$HOME/.claude/hooks/.learnings-branch"
BRANCH_OPTION=""
PROFILE_FILE="$HOME/.claude/hooks/.learnings-profile"
PROFILE_OPTION=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --profile)
      [ "$#" -ge 2 ] || { echo "--profile 값이 필요합니다." >&2; exit 1; }
      PROFILE_OPTION="$2"
      case "$PROFILE_OPTION" in user|maintainer) ;; *) echo "잘못된 프로필" >&2; exit 1 ;; esac
      shift 2 ;;
    --branch)
      [ "$#" -ge 2 ] || { echo "--branch 값이 필요합니다." >&2; exit 1; }
      BRANCH_OPTION="$2"
      [[ "$BRANCH_OPTION" =~ ^[A-Za-z0-9._/-]+$ ]] && [[ "$BRANCH_OPTION" != *..* ]] || { echo "잘못된 브랜치명" >&2; exit 1; }
      shift 2 ;;
    *) echo "알 수 없는 옵션: $1" >&2; exit 1 ;;
  esac
done
BRANCH="${LEARNINGS_BRANCH:-${BRANCH_OPTION:-$(cat "$BRANCH_FILE" 2>/dev/null || echo main)}}"
[[ "$BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] && [[ "$BRANCH" != *..* ]] || { echo "잘못된 브랜치명" >&2; exit 1; }
PROFILE="${LEARNINGS_PROFILE:-${PROFILE_OPTION:-$(cat "$PROFILE_FILE" 2>/dev/null || echo user)}}"
case "$PROFILE" in user|maintainer) ;; *) echo "잘못된 프로필" >&2; exit 1 ;; esac
if [ -n "$PROFILE_OPTION" ]; then
  mkdir -p "$(dirname "$PROFILE_FILE")"
  if [ "$PROFILE_OPTION" = user ]; then
    rm -f "$PROFILE_FILE"
  else
    printf '%s\n' "$PROFILE_OPTION" > "$PROFILE_FILE"
  fi
fi
KB_SPEC="claude-library-mcp"
if [ "$BRANCH" != main ]; then
  KB_SPEC="git+https://github.com/kangraemin/learnings-for-claude@$BRANCH#subdirectory=mcp-server"
fi
if [ -n "$BRANCH_OPTION" ]; then
  mkdir -p "$(dirname "$BRANCH_FILE")"
  if [ "$BRANCH_OPTION" = main ]; then
    rm -f "$BRANCH_FILE"
  else
    printf '%s\n' "$BRANCH_OPTION" > "$BRANCH_FILE"
  fi
  rm -f "$HOME/.claude/hooks/.learnings-version-checked"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="$HOME/.claude"
LIB_DIR="$HOME/claude-library"
SETTINGS="$CLAUDE_DIR/settings.json"

# settings.json 은 read-modify-write 라 동시 실행 시 등록이 중복된다
# (grep 가드 → jq → mv 사이에 다른 프로세스가 끼어든다).
# mkdir 의 원자성을 이용한 잠금. 죽은 프로세스가 남긴 잠금은 회수한다.
LOCK_DIR="$CLAUDE_DIR/.settings.lock"
mkdir -p "$CLAUDE_DIR" 2>/dev/null || true
_lock_i=0
while ! mkdir "$LOCK_DIR" 2>/dev/null; do
  _lock_i=$((_lock_i + 1))
  if [ "$_lock_i" -gt 100 ]; then
    # 죽은 잠금 회수. `mkdir || true; break` 로 하면 대기하던 프로세스가
    # 전원 동시에 break 해 임계구역에 같이 들어간다 — 회수에 성공한
    # 하나만 진행하고 나머지는 계속 경쟁시킨다.
    rm -rf "$LOCK_DIR" 2>/dev/null
    _lock_i=0
  fi
  sleep 0.1
done
trap 'rm -rf "$LOCK_DIR" 2>/dev/null' EXIT INT TERM

# settings.json 이 깨져 있으면 모든 jq 등록이 조용히 실패한다.
# 그런데도 "등록" 메시지를 찍고 exit 0 으로 끝나 사용자가 설치됐다고 믿는다.
if [ -f "$SETTINGS" ] && command -v jq >/dev/null 2>&1; then
  if ! jq -e . "$SETTINGS" >/dev/null 2>&1; then
    echo "⛔ $SETTINGS 가 유효한 JSON 이 아니다. 먼저 고친 뒤 다시 실행하라." >&2
    exit 1
  fi
fi
HOOK_DEST="$CLAUDE_DIR/hooks/library-sync.sh"

# 설치 전 원본을 한 번만 백업한다. 설치 중간에 다시 쓰면 새 훅이 섞인다.
for _f in "$SETTINGS" "$HOME/.claude.json" ${CLAUDE_CONFIG_DIR:+"$CLAUDE_CONFIG_DIR/.claude.json"}; do
  [ -f "$_f" ] || continue
  if command -v jq >/dev/null 2>&1 && ! jq -e . "$_f" >/dev/null 2>&1; then continue; fi
  cp -p "$_f" "$_f.bak"
done

# --- 언어 선택 / Language selection ---
echo "Select language / 언어를 선택하세요"
echo "  1) 한국어"
echo "  2) English"
printf ">>> "
read -r _lang_choice </dev/tty
if [ "$_lang_choice" = "2" ]; then
  _LANG=en
else
  _LANG=ko
fi

msg() {
  if [ "$_LANG" = "en" ]; then
    printf '%s' "$2"
  else
    printf '%s' "$1"
  fi
}

echo ""
echo "$(msg 'learnings-for-claude 설치 중...' 'Installing learnings-for-claude...')"
echo ""

# --- git 관리 방식 결정 ---
if git -C "$CLAUDE_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  echo "$(msg '~/.claude 가 git repo로 감지됐습니다.' '~/.claude detected as a git repo.')"
  echo "$(msg '.claude-library/ 를 어떻게 관리하시겠습니까?' 'How would you like to manage .claude-library/?')"
  echo "  1) $(msg 'git 추적 안 함 (.gitignore에 추가)' 'Do not track in git (add to .gitignore)')"
  echo "  2) $(msg '기존 ~/.claude repo에 포함' 'Include in existing ~/.claude repo')"
  echo "  3) $(msg '별도 private repo로 관리' 'Manage as a separate private repo')"
  printf "$(msg '선택' 'Select') [1/2/3]: "
  read -r git_choice </dev/tty
  IS_GIT=true
else
  echo "$(msg '~/.claude 가 git repo가 아닙니다.' '~/.claude is not a git repo.')"
  echo "$(msg '.claude-library/ 를 어떻게 관리하시겠습니까?' 'How would you like to manage .claude-library/?')"
  echo "  1) $(msg '로컬만 유지 (git 없음)' 'Keep local only (no git)')"
  echo "  2) $(msg 'private repo로 관리' 'Manage as a private repo')"
  printf "$(msg '선택' 'Select') [1/2]: "
  read -r git_choice </dev/tty
  IS_GIT=false
fi

echo ""

# --- .claude-library/ 구조 생성 ---
mkdir -p "$LIB_DIR/library"

if [ ! -f "$LIB_DIR/LIBRARY.md" ]; then
  cat > "$LIB_DIR/LIBRARY.md" << 'EOF'
# Library

> 작업에서 도출된 지식 저장소.
> 카테고리 → 주제 → 지식 파일 계층으로 구성.
> 실험/작업 전 관련 카테고리를 찾아보고, 주제 index.md를 읽는다.

EOF
fi

if [ ! -f "$LIB_DIR/GUIDE.md" ]; then
  curl -sf --max-time 10 "https://raw.githubusercontent.com/kangraemin/learnings-for-claude/$BRANCH/GUIDE.md" \
    -o "$LIB_DIR/GUIDE.md" 2>/dev/null || \
  cat > "$LIB_DIR/GUIDE.md" << 'EOF'
# Library 작성 가이드

## 구조

도서관처럼 카테고리 → 주제 → 지식 파일 계층으로 구성한다.

```
library/
  equity/       ← 미국 주식/ETF 전략
  crypto/       ← 코인 전략
  ml/           ← 머신러닝/모델
  macro/        ← 거시경제
  claude/       ← Claude 행동 패턴
```

### 카테고리 예시
- `equity` — 미국 주식/ETF 전략, 레버리지 ETF
- `crypto` — 코인 전략 (BTC/ETH/XRP 등)
- `ml` — 머신러닝/모델
- `macro` — 거시경제
- `claude` — Claude 행동 패턴, 프롬프트
- 필요하면 새 카테고리 추가

## 언제 기록하나

- 실험/백테스트에서 뭔가 배웠을 때
- 아티클/논문에서 유효한 인사이트를 얻었을 때
- 사용자가 접근법을 수정했을 때
- 더 나은 방법을 발견했을 때
- **개발 중 삽질로 알게 된 API/라이브러리 동작** — 에러로 발견한 것, 문서에 없는 것, 다음에 또 삽질할 것 같은 것. 발견 즉시 기록한다. 사용자가 요청하기 전에.
- 세션 종료/compact 시 — 위 경우를 놓쳤다면 그때 정리

## 지식 파일 형식

```markdown
---
type: Lesson
title: 제목
description: 한 줄 요약
tags: [category, topic]
status: stable
generated: { by: claude-code, at: YYYY-MM-DDTHH:MM:SSZ }
sources:
  - id: origin
    resource: note:slug
    title: 실험명 / 링크 / 경험
---

# 제목

## 내용
핵심 내용. 데이터, 수치, 상황 설명.

## 시사점
이 지식에서 얻은 것.
```

## 하지 말 것

- 미결이라도 기록할 가치가 있으면 기록한다 (억지로 결론 내리지 않는다)
- 파일명에 날짜 붙이지 않는다
- 오타/포맷 수정은 기록하지 않는다
EOF
fi

if [ ! -f "$LIB_DIR/TAXONOMY.md" ]; then
  curl -sf --max-time 10 "https://raw.githubusercontent.com/kangraemin/learnings-for-claude/$BRANCH/TAXONOMY.md" \
    -o "$LIB_DIR/TAXONOMY.md" 2>/dev/null || \
  cp "$SCRIPT_DIR/TAXONOMY.md" "$LIB_DIR/TAXONOMY.md" 2>/dev/null || true
fi

if [ ! -f "$LIB_DIR/library/_template.md" ]; then
  cat > "$LIB_DIR/library/_template.md" << 'EOF'
---
type: Lesson
title: 제목
description: 한 줄 요약
tags: [category, topic]
status: stable
generated: { by: claude-code, at: YYYY-MM-DDTHH:MM:SSZ }
sources:
  - id: origin
    resource: note:slug
    title: 실험명 / 링크 / 경험
---

# 제목

## 내용
핵심 내용. 데이터, 수치, 상황 설명.

## 시사점
이 지식에서 얻은 것.
EOF
fi

# 활동 로그는 로컬 기록이다. 없으면 SessionEnd 마다 커밋·푸시된다.
if [ ! -f "$LIB_DIR/.gitignore" ]; then
  printf '# 활동 로그는 로컬 기록 — 매 세션 커밋 대상이 아니다\n.activity/\n' > "$LIB_DIR/.gitignore"
fi

# 검색 로그에는 프롬프트 원문이 포함되므로 추적 대상에서 제외한다.
# 기존 추적 파일의 인덱스나 이력은 변경하지 않는다.
mkdir -p "$LIB_DIR"
if ! grep -qxF '.activity/search-*.jsonl' "$LIB_DIR/.gitignore" 2>/dev/null; then
  printf '\n.activity/search-*.jsonl\n' >> "$LIB_DIR/.gitignore"
fi

echo "  $(msg '~/claude-library/ 생성' '~/claude-library/ created')"

# --- git 설정 ---
NEED_GITIGNORE=false
NEED_REPO=false

if [ "$IS_GIT" = true ]; then
  if [ "$git_choice" = "1" ] || [ "$git_choice" = "3" ]; then
    NEED_GITIGNORE=true
  fi
  if [ "$git_choice" = "3" ]; then
    NEED_REPO=true
  fi
else
  if [ "$git_choice" = "2" ]; then
    NEED_REPO=true
  fi
fi

if [ "$NEED_GITIGNORE" = true ]; then
  GITIGNORE="$CLAUDE_DIR/.gitignore"
  # 라이브러리가 $CLAUDE_DIR 밖(~/claude-library)으로 이전됐다.
  # 레포 밖 경로는 .gitignore 로 무시할 대상이 아니다 — 옛 항목만 정리한다.
  case "$LIB_DIR/" in
    "$CLAUDE_DIR"/*)
      LIB_REL="${LIB_DIR#$CLAUDE_DIR/}"
      if ! grep -qF "$LIB_REL/" "$GITIGNORE" 2>/dev/null; then
        echo "$LIB_REL/" >> "$GITIGNORE"
        echo "  $(msg ".gitignore에 $LIB_REL/ 추가" "Added $LIB_REL/ to .gitignore")"
      fi
      ;;
    *)
      # 옛 위치 항목이 남아 있으면 제거 (이제 존재하지 않는 경로)
      if [ -f "$GITIGNORE" ] && grep -qF ".claude-library/" "$GITIGNORE" 2>/dev/null; then
        # grep -v 는 남는 줄이 0이면 exit 1 이라 `&& mv` 가 실행되지 않는다.
        # 그러면 원본이 안 바뀐 채 "제거함" 메시지만 나가고 .tmp 가 고아로 남는다.
        grep -vF ".claude-library/" "$GITIGNORE" > "$GITIGNORE.tmp" || true
        if mv "$GITIGNORE.tmp" "$GITIGNORE"; then
          echo "  $(msg '.gitignore 의 옛 .claude-library/ 항목 제거' 'Removed stale .claude-library/ from .gitignore')"
        else
          rm -f "$GITIGNORE.tmp"
          echo "  $(msg '경고: .gitignore 정리 실패' 'warning: failed to clean .gitignore')"
        fi
      fi
      echo "  $(msg "라이브러리가 $LIB_DIR (레포 밖) 라 .gitignore 항목 불필요" "Library at $LIB_DIR is outside the repo; no .gitignore entry needed")"
      ;;
  esac
fi

if [ "$NEED_REPO" = true ]; then
  printf "  $(msg '기존 private repo가 있나요?' 'Do you have an existing private repo?') [y/n]: "
  read -r has_existing </dev/tty
  printf "  $(msg 'private repo URL을 입력하세요' 'Enter private repo URL'): "
  read -r repo_url </dev/tty
  if [ -z "$repo_url" ]; then
    echo "  $(msg '오류: repo URL을 입력해야 합니다. 설치를 중단합니다.' 'Error: repo URL is required. Aborting installation.')"
    exit 1
  fi
  if [ "$has_existing" = "y" ] || [ "$has_existing" = "Y" ]; then
    # 기존 repo → clone 후 템플릿 파일만 보완
    TMPDIR_INIT=$(mktemp -d)
    cp -r "$LIB_DIR/." "$TMPDIR_INIT/"
    rm -rf "$LIB_DIR"
    if git clone -q "$repo_url" "$LIB_DIR" 2>/dev/null; then
      [ -f "$LIB_DIR/GUIDE.md" ] || cp "$TMPDIR_INIT/GUIDE.md" "$LIB_DIR/"
      [ -f "$LIB_DIR/LIBRARY.md" ] || cp "$TMPDIR_INIT/LIBRARY.md" "$LIB_DIR/"
      # 검색 로그에는 프롬프트 원문이 포함되므로 추적 대상에서 제외한다.
      # 기존 추적 파일의 인덱스나 이력은 변경하지 않는다.
      mkdir -p "$LIB_DIR"
      if ! grep -qxF '.activity/search-*.jsonl' "$LIB_DIR/.gitignore" 2>/dev/null; then
        printf '\n.activity/search-*.jsonl\n' >> "$LIB_DIR/.gitignore"
      fi

      mkdir -p "$LIB_DIR/library"
      [ -f "$LIB_DIR/library/_template.md" ] || cp "$TMPDIR_INIT/library/_template.md" "$LIB_DIR/library/"
      echo "  $(msg '기존 repo clone 완료' 'Cloned existing repo')"
    else
      mv "$TMPDIR_INIT" "$LIB_DIR"
      echo "  $(msg '오류: repo clone 실패. URL을 확인하세요.' 'Error: repo clone failed. Check the URL.')"
      exit 1
    fi
    rm -rf "$TMPDIR_INIT"
  else
    # 새 repo → 현재 구조 그대로 push
    if [ ! -d "$LIB_DIR/.git" ]; then
      git -C "$LIB_DIR" init -q
      git -C "$LIB_DIR" remote add origin "$repo_url"
    fi
    git -C "$LIB_DIR" add -A
    git -C "$LIB_DIR" commit -q -m "feat: learnings-for-claude initial setup" 2>/dev/null || true
    git -C "$LIB_DIR" push -u origin HEAD
    echo "  $(msg '새 repo 초기화 및 push 완료' 'Initialized and pushed new repo')"
  fi
fi

# --- ~/.claude/CLAUDE.md에 규칙 추가/업데이트 ---
GLOBAL_CLAUDE="$CLAUDE_DIR/CLAUDE.md"
RULES_SRC="$SCRIPT_DIR/templates/claude-rules.md"

_inject_rules() {
  local target="$1"
  if [ ! -f "$RULES_SRC" ]; then
    echo "  $(msg '경고: templates/claude-rules.md 없음 — 스킵' 'Warning: templates/claude-rules.md not found — skipped')"
    return
  fi
  python3 - "$target" "$RULES_SRC" << 'PYEOF'
import sys, shutil
from pathlib import Path
target, src = map(Path, sys.argv[1:3])
content = target.read_bytes() if target.exists() else b""
template = src.read_bytes()
start = b"<!-- learnings-for-claude:rules start -->"
end = b"<!-- learnings-for-claude:rules end -->"
valid = (content.count(start) == content.count(end) == 1
         and content.index(start) < content.index(end))
if start in content or end in content:
    if not valid:
        print("경고: CLAUDE.md 관리 마커가 올바른 한 쌍이 아님 — 원본 유지")
        sys.exit(0)
    block = template[template.index(start):template.index(end) + len(end)]
    updated = content[:content.index(start)] + block + content[content.index(end) + len(end):]
else:
    updated = None
    if "## Library 시스템".encode() in content:
        Path(str(target) + ".library-rules.new").write_bytes(template)
        print("  CLAUDE.md 원본 유지 — 새 규칙: CLAUDE.md.library-rules.new")
    else:
        # 기존 사용자 규칙 바이트를 유지하고 sentinel 앞에 새 영역을 추가한다.
        idx = content.find(b"# ---")
        if idx < 0:
            idx = len(content)
        updated = content[:idx] + b"\n\n" + template + b"\n" + content[idx:]
if updated is not None and updated != content:
    if target.exists():
        shutil.copyfile(target, str(target) + ".bak")
    target.write_bytes(updated)
    print("  CLAUDE.md 관리 규칙 갱신 (기존 파일 백업: CLAUDE.md.bak)")
PYEOF
}

mkdir -p "$(dirname "$GLOBAL_CLAUDE")"
  _inject_rules "$GLOBAL_CLAUDE"

# --- SessionEnd / PostCompact 훅 등록 ---
if ! command -v jq >/dev/null 2>&1; then
  echo "  $(msg '경고: jq 없음 — 훅 스킵 (brew install jq 후 재설치 권장)' 'Warning: jq not found — hooks skipped (install jq and re-run)')"
elif grep -qF "library-sync" "$SETTINGS" 2>/dev/null; then
  echo "  $(msg '훅 이미 존재 — 스킵' 'Hooks already exist — skipped')"
else
  mkdir -p "$(dirname "$HOOK_DEST")"
  cp "$SCRIPT_DIR/hooks/library-sync.sh" "$HOOK_DEST"
  chmod +x "$HOOK_DEST"

  [ -f "$SETTINGS" ] || echo "{\"hooks\":{}}" > "$SETTINGS"

  HOOK_JSON="{\"hooks\":[{\"type\":\"command\",\"command\":\"$HOOK_DEST\",\"timeout\":30}]}"
  jq --argjson hook "$HOOK_JSON" '
    .hooks.SessionEnd = (.hooks.SessionEnd // []) + [$hook] |
    .hooks.PostCompact = (.hooks.PostCompact // []) + [$hook]
  ' "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"

  echo "  $(msg 'SessionEnd / PostCompact 훅 등록' 'SessionEnd / PostCompact hooks registered')"
fi

# --- Stop hook: library 저장 체크 ---
SAVE_CHECK_DEST="$CLAUDE_DIR/hooks/library-save-check.sh"

# 재설치에서도 PreCompact를 지원하는 최신 발췌기를 배치한다.
mkdir -p "$CLAUDE_DIR/hooks"
cp "$SCRIPT_DIR/hooks/library-save-check.sh" "$SAVE_CHECK_DEST"
chmod +x "$SAVE_CHECK_DEST"
if grep -qF "library-save-check" "$SETTINGS" 2>/dev/null; then
  echo "  $(msg 'library-save-check 훅 이미 존재 — 스킵' 'library-save-check hook already exists — skipped')"
elif ! command -v jq >/dev/null 2>&1; then
  echo "  $(msg '경고: jq 없음 — Stop 훅 스킵' 'Warning: jq not found — Stop hook skipped')"
else
  cp "$SCRIPT_DIR/hooks/library-save-check.sh" "$SAVE_CHECK_DEST"
  chmod +x "$SAVE_CHECK_DEST"

  SAVE_CHECK_JSON="{\"hooks\":[{\"type\":\"command\",\"command\":\"$SAVE_CHECK_DEST\",\"timeout\":10}]}"
  jq --argjson hook "$SAVE_CHECK_JSON" '
    .hooks.Stop = (.hooks.Stop // []) + [$hook]
  ' "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"

  echo "  $(msg 'Stop 훅 등록: library-save-check.sh' 'Stop hook registered: library-save-check.sh')"
fi

# 정책 이력 런타임과 사용량 로거 배치
# 정책 변경 이력 차단 검사(policy-changelog-check.sh)는 2026-10-22에 뺐다. 이력은 git 커밋에 남는다.
rm -f "$HOME/.claude/hooks/policy-changelog-check.sh"
if [ "$PROFILE" = user ]; then
  rm -f "$HOME/.claude/hooks/policy-changelog.py"
fi
for hook in policy-changelog.py library-usage-log.sh; do
  if [ "$PROFILE" = user ] && [ "$hook" != library-usage-log.sh ]; then continue; fi
  if [ -f "$SCRIPT_DIR/hooks/$hook" ]; then
    mkdir -p "$HOME/.claude/hooks"
    cp "$SCRIPT_DIR/hooks/$hook" "$HOME/.claude/hooks/$hook"
    chmod +x "$HOME/.claude/hooks/$hook"
  fi
done

# 턴 사용량 기록: 기존 등록을 정규화해 중복을 없애고, 예전 정책 이력 검사 등록은 지운다.
if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ]; then
  jq --arg policy "$HOME/.claude/hooks/policy-changelog-check.sh" \
     --arg usage "$HOME/.claude/hooks/library-usage-log.sh" '
    def strip($cmd): map(.hooks |= map(select(.command != $cmd))) | map(select(.hooks | length > 0));
    .hooks.SessionStart = ((.hooks.SessionStart // []) | strip($policy)) |
    .hooks.Stop = (((.hooks.Stop // []) | strip($policy) | strip($usage)) +
      [{hooks: [{type: "command", command: $usage, async: true, timeout: 30}]}])
  ' "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
fi

# 마지막 관리값과 같을 때만 프로필 기본값을 갱신한다.
python3 - "$SETTINGS" "$PROFILE" <<'PYPROFILE'
import json, os, sys
from pathlib import Path
path = Path(sys.argv[1])
if path.exists():
    settings = json.loads(path.read_text())
    env = settings.setdefault('env', {})
    marker = path.parent / 'hooks/.learnings-usage-log'
    previous = marker.read_text().strip() if marker.exists() else None
    current = env.get('LIBRARY_USAGE_LOG')
    if current is None or (previous is not None and current == previous):
        value = 'full' if sys.argv[2] == 'maintainer' else 'aggregate'
        env['LIBRARY_USAGE_LOG'] = value
        temporary = path.with_name(path.name + '.profile.tmp')
        temporary.write_text(json.dumps(settings, ensure_ascii=False, indent=2) + '\n')
        temporary.replace(path)
        marker.parent.mkdir(parents=True, exist_ok=True)
        marker.write_text(value + '\n')
    elif marker.exists():
        marker.unlink()
PYPROFILE

# PreCompact는 같은 발췌기를 사용하며 다음 Stop에 리뷰를 맡긴다.
if command -v jq >/dev/null 2>&1 && [ -f "$SETTINGS" ]; then
  jq --arg cmd "$HOME/.claude/hooks/library-save-check.sh" '
    .hooks.PreCompact = (
      [(.hooks.PreCompact // [])[] |
        .hooks |= map(select(.command != $cmd)) | select(.hooks | length > 0)] +
      [{hooks: [{type: "command", command: $cmd, timeout: 10}]}])
  ' "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
fi

# --- PreToolUse 훅: library-allow (permission dialog 우회) ---
LIBRARY_ALLOW_DEST="$CLAUDE_DIR/hooks/library-allow.sh"

if [ "$(jq -r '.permissions.defaultMode // ""' "$SETTINGS" 2>/dev/null)" = bypassPermissions ]; then
  # 권한 확인 창이 아예 없으면 허용 응답은 효과가 없고 Write/Edit 마다 실행 비용만 든다
  echo "  $(msg 'bypassPermissions — library-allow 훅 불필요, 스킵' 'bypassPermissions — library-allow hook not needed, skipped')"
elif grep -qF "library-allow" "$SETTINGS" 2>/dev/null; then
  echo "  $(msg 'library-allow 훅 이미 존재 — 스킵' 'library-allow hook already exists — skipped')"
elif ! command -v jq >/dev/null 2>&1; then
  echo "  $(msg '경고: jq 없음 — library-allow 훅 스킵' 'Warning: jq not found — library-allow hook skipped')"
else
  cp "$SCRIPT_DIR/hooks/library-allow.sh" "$LIBRARY_ALLOW_DEST"
  chmod +x "$LIBRARY_ALLOW_DEST"

  LIBRARY_ALLOW_JSON="{\"matcher\":\"Write|Edit|MultiEdit\",\"hooks\":[{\"type\":\"command\",\"command\":\"$LIBRARY_ALLOW_DEST\",\"timeout\":3}]}"
  jq --argjson hook "$LIBRARY_ALLOW_JSON" '
    .hooks.PreToolUse = (.hooks.PreToolUse // []) + [$hook]
  ' "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"

  echo "  $(msg 'PreToolUse 훅 등록: library-allow.sh' 'PreToolUse hook registered: library-allow.sh')"
fi

# --- SessionStart 자동 업데이트 체크 훅 등록 ---
UPDATE_CHECK_DEST="$CLAUDE_DIR/hooks/learnings-update-check.sh"

cp "$SCRIPT_DIR/scripts/update-check.sh" "$UPDATE_CHECK_DEST"
chmod +x "$UPDATE_CHECK_DEST"

if grep -qF "learnings-update-check" "$SETTINGS" 2>/dev/null; then
  echo "  $(msg '자동 업데이트 훅 이미 존재 — 스킵' 'Auto-update hook already exists — skipped')"
else

  if command -v jq >/dev/null 2>&1; then
    CHECK_HOOK_JSON="{\"hooks\":[{\"type\":\"command\",\"command\":\"$UPDATE_CHECK_DEST\",\"timeout\":15,\"async\":true}]}"
    jq --argjson hook "$CHECK_HOOK_JSON" \
      '.hooks.SessionStart = (.hooks.SessionStart // []) + [$hook]' \
      "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
  fi

  echo "  $(msg 'SessionStart 자동 업데이트 체크 등록' 'SessionStart auto-update check registered')"
fi

# 설치한 소스의 버전을 기록한다.
INSTALLED_SHA=$(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)
printf '%s@%s\n' "$BRANCH" "$INSTALLED_SHA" > "$CLAUDE_DIR/hooks/.learnings-version"

# --- 구버전 정리: policy-inject.sh → decision-inject.sh 개명 마이그레이션 ---
if [ -f "$CLAUDE_DIR/hooks/policy-inject.sh" ]; then
  rm -f "$CLAUDE_DIR/hooks/policy-inject.sh"
  if command -v jq >/dev/null 2>&1; then
    # `(.hooks.X // []) |= f` 는 키가 없으면 Invalid path expression 이 된다
    if jq '.hooks.SessionStart |= ((. // [])
            | map(.hooks |= map(select((.command // "") | test("policy-inject.sh") | not)))
            | map(select((.hooks | length) > 0)))' \
      "$SETTINGS" > "$SETTINGS.tmp.$$"; then
      mv "$SETTINGS.tmp.$$" "$SETTINGS"
    else
      rm -f "$SETTINGS.tmp.$$"
    fi
  fi
  echo "  $(msg '구버전 policy-inject 훅 제거' 'removed legacy policy-inject hook')"
fi

# --- decision 훅 설치 (결정사항 주입 + 활동 로그) ---
mkdir -p "$CLAUDE_DIR/hooks"
for H in decision-inject library-activity-log; do
  # 소스가 없으면 건너뛴다 — cp 실패가 set -e 로 설치 전체를 죽이면 안 된다
  if [ -f "$SCRIPT_DIR/hooks/$H.sh" ]; then
    cp "$SCRIPT_DIR/hooks/$H.sh" "$CLAUDE_DIR/hooks/$H.sh"
    chmod +x "$CLAUDE_DIR/hooks/$H.sh"
  else
    echo "  $(msg "경고: $H.sh 소스 없음 — 스킵" "warning: $H.sh source missing — skipped")"
  fi
done
# decision-inject.sh 는 본체 decision_inject.py 를 exec 한다
[ -f "$SCRIPT_DIR/hooks/decision_inject.py" ] && cp "$SCRIPT_DIR/hooks/decision_inject.py" "$CLAUDE_DIR/hooks/decision_inject.py"

if command -v jq >/dev/null 2>&1; then
  # SessionStart: 현재 레포의 active 결정사항 주입
  if [ -f "$CLAUDE_DIR/hooks/decision-inject.sh" ] && ! grep -qF "decision-inject.sh" "$SETTINGS" 2>/dev/null; then
    jq --argjson hook "{\"hooks\":[{\"type\":\"command\",\"command\":\"$CLAUDE_DIR/hooks/decision-inject.sh\",\"timeout\":10}]}" \
      '.hooks.SessionStart = (.hooks.SessionStart // []) + [$hook]' \
      "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
    echo "  $(msg 'SessionStart 결정사항 주입 훅 등록' 'SessionStart decision inject hook registered')"
  fi

  # PostToolUse: library/decision 쓰기 활동 로그
  if [ -f "$CLAUDE_DIR/hooks/library-activity-log.sh" ] && ! grep -qF "library-activity-log.sh" "$SETTINGS" 2>/dev/null; then
    jq --argjson hook "{\"matcher\":\"Write|Edit|MultiEdit\",\"hooks\":[{\"type\":\"command\",\"command\":\"$CLAUDE_DIR/hooks/library-activity-log.sh\",\"timeout\":10}]}" \
      '.hooks.PostToolUse = (.hooks.PostToolUse // []) + [$hook]' \
      "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
    echo "  $(msg 'PostToolUse 활동 로그 훅 등록' 'PostToolUse activity log hook registered')"
  fi
fi

# --- session-review 스킬 설치 ---
SKILL_DIR="$CLAUDE_DIR/skills/session-review"
if [ -d "$SKILL_DIR" ]; then
  echo "  $(msg 'session-review 스킬 이미 존재 — 스킵' 'session-review skill already exists — skipped')"
else
  mkdir -p "$SKILL_DIR"
  cat > "$SKILL_DIR/SKILL.md" << 'EOF'
---
name: session-review
description: 세션에서 배울게있는지 정리하고 library에 저장. '배운 거 정리해줘', '이번 세션 정리', '세션 리뷰', 'session review', '오늘 배운 거', '이번 대화에서 건진 거' 같은 요청 시 반드시 이 스킬을 사용. 기술적 발견, 삽질 해결, API 동작, 설계 결정 등 다음에 또 쓸 만한 게 있는지 확인할 때도 트리거.
---

# Session Review

이번 세션 대화를 돌아보고 library에 저장할 가치가 있는 지식을 추출한다.

## 판단 기준

저장할 가치가 있는 것:
- 삽질로 알게 된 API/라이브러리 동작 (에러로 발견한 것, 문서에 없는 것)
- 설계 결정과 그 이유 (왜 A 대신 B를 선택했는지)
- 시도했다가 실패한 접근법과 이유
- 앞으로 같은 상황에서 다시 쓸 수 있는 패턴/인사이트

저장하지 않는 것:
- 이번 작업에만 해당하는 일회성 정보
- 코드 파일에 이미 반영된 내용
- git history에서 확인 가능한 것
- 오타/포맷 수정

**아무것도 없으면 "이번 세션에서 저장할 내용 없음"으로 끝낸다. 억지로 만들지 않는다.**

## 플로우

1. **스캔**: 이번 세션 대화 전체를 돌아보며 위 기준에 맞는 것 목록화
2. **저장**: 바로 library에 파일로 작성 (확인 없이)
3. **커밋**: git commit & push
4. **보고**: 저장한 내용 한 줄 요약으로 알림

확인 단계 없이 바로 저장한다. 사용자가 "정리해줘"라고 했으면 저장까지가 요청의 범위다.

## 저장 방법

Library 경로: `~/claude-library/library/`

### 카테고리 판단
**도서관에서 책을 정리하듯, 지식의 주제(도메인) 기준으로 분류한다.**
- "이 지식이 무엇에 관한 것인지"로 판단. CLAUDE.md 목차에서 가장 가까운 카테고리 선택, 없으면 새로 생성
- ❌ `kaggle/`, `spring/`, `claude/` 같은 도구명/플랫폼명 카테고리 금지

### 파일 작성 순서
1. `~/claude-library/library/[카테고리]/[주제]/[파일명].md` 생성
2. 주제 `index.md` 생성 또는 업데이트 + `관련:` 태그 추가 (관련 주제가 있으면)
3. `~/claude-library/LIBRARY.md` 업데이트
4. `~/.claude/CLAUDE.md` 목차에 새 주제 추가 (없으면)

### 지식 파일 형식
```markdown
---
type: Lesson
title: 제목
description: 한 줄 요약
tags: [category, topic]
status: stable
generated: { by: claude-code, at: YYYY-MM-DDTHH:MM:SSZ }
sources:
  - id: origin
    resource: note:slug
    title: 실험명 / 링크 / 경험
---

# 제목

## 내용
핵심 내용. 구체적으로.

## 시사점
다음에 이 지식을 어떻게 쓸 수 있는지.
```

## 커밋
```bash
git -C ~/claude-library add -A
git -C ~/claude-library commit -m "feat: [주제] 추가"
git -C ~/claude-library push
```

저장 후: `📚 library에 추가: [경로]` 한 줄로 알린다.
EOF
  echo "  $(msg 'session-review 스킬 설치' 'session-review skill installed')"
fi

# --- update-learnings 스킬 설치 ---
SKILL_DIR="$CLAUDE_DIR/skills/update-learnings"
if [ -d "$SKILL_DIR" ]; then
  echo "  $(msg 'update-learnings 스킬 이미 존재 — 스킵' 'update-learnings skill already exists — skipped')"
else
  mkdir -p "$SKILL_DIR"
  cat > "$SKILL_DIR/SKILL.md" << 'EOF'
---
description: learnings-for-claude 최신 버전 확인 및 업데이트
---

# /update-learnings

## 플로우

1. update-check.sh 경로 탐색:
   - `~/.claude/hooks/learnings-update-check.sh`
   - 없으면 "learnings-update-check.sh를 찾을 수 없습니다. install.sh를 먼저 실행하세요." 출력 후 종료
2. `bash "~/.claude/hooks/learnings-update-check.sh" --check-only` 로 현재/최신 버전 확인
3. 결과 출력:
   - `up-to-date` → "최신 버전입니다 (SHA)" 출력 후 종료
   - `update-available` → 현재/최신 SHA 보여주고 업데이트 여부 확인
4. 업데이트 확인 시 `bash "~/.claude/hooks/learnings-update-check.sh" --force` 실행
5. 완료 메시지 출력
EOF
  echo "  $(msg 'update-learnings 스킬 설치' 'update-learnings skill installed')"
fi

# --- code-lesson 스킬 설치 ---
SKILL_DIR="$CLAUDE_DIR/skills/code-lesson"
if [ -d "$SKILL_DIR" ]; then
  echo "  $(msg 'code-lesson 스킬 이미 존재 — 업데이트' 'code-lesson skill already exists — updating')"
fi
mkdir -p "$SKILL_DIR"
cp "$SCRIPT_DIR/skills/code-lesson/SKILL.md" "$SKILL_DIR/SKILL.md"
echo "  $(msg 'code-lesson 스킬 설치' 'code-lesson skill installed')"

# --- code-lesson Stop hook 등록 ---
CODE_LESSON_DEST="$CLAUDE_DIR/hooks/code-lesson-check.sh"

if grep -qF "code-lesson-check" "$SETTINGS" 2>/dev/null; then
  echo "  $(msg 'code-lesson-check 훅 이미 존재 — 스킵' 'code-lesson-check hook already exists — skipped')"
elif ! command -v jq >/dev/null 2>&1; then
  echo "  $(msg '경고: jq 없음 — code-lesson 훅 스킵' 'Warning: jq not found — code-lesson hook skipped')"
else
  cp "$SCRIPT_DIR/hooks/code-lesson-check.sh" "$CODE_LESSON_DEST"
  chmod +x "$CODE_LESSON_DEST"

  CODE_LESSON_JSON="{\"hooks\":[{\"type\":\"command\",\"command\":\"$CODE_LESSON_DEST\",\"timeout\":10}]}"
  jq --argjson hook "$CODE_LESSON_JSON" '
    .hooks.Stop = (.hooks.Stop // []) + [$hook]
  ' "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"

  echo "  $(msg 'Stop 훅 등록: code-lesson-check.sh' 'Stop hook registered: code-lesson-check.sh')"
fi

# 순간 검색 훅은 프로필과 무관하게 공통 등록한다.
source "$SCRIPT_DIR/scripts/library-hooks.sh"
LFC_KEEP_BACKUP=1 configure_library_hooks "$SCRIPT_DIR"

# --- MCP 서버 등록 ---
if command -v jq >/dev/null 2>&1; then
  source "$SCRIPT_DIR/scripts/update-check.sh"
  LFC_KEEP_BACKUP=1 update_library_mcp "$BRANCH" "$KB_SPEC" install
  echo "  $(msg 'MCP 서버 등록: claude-library-mcp (uvx)' 'MCP server registered: claude-library-mcp (uvx)')"
fi

# --- permissions: library 경로 허용 ---
if command -v jq >/dev/null 2>&1; then
  if jq -e '.permissions.allow // [] | map(select(test("claude-library"))) | length > 0' "$SETTINGS" >/dev/null 2>&1; then
    echo "  $(msg 'library 경로 권한 이미 존재 — 스킵' 'Library path permissions already exist — skipped')"
  else
    jq --arg home "$HOME" '
      .permissions.allow = ((.permissions.allow // []) + [
        "Write(~/claude-library/**)",
        "Edit(~/claude-library/**)",
        ("Write(" + $home + "/claude-library/**)"),
        ("Edit(" + $home + "/claude-library/**)")
      ] | unique) |
      .permissions.additionalDirectories = ((.permissions.additionalDirectories // []) + [
        ($home + "/claude-library")
      ] | unique)
    ' "$SETTINGS" > "$SETTINGS.tmp.$$"
    mv "$SETTINGS.tmp.$$" "$SETTINGS"
    echo "  $(msg 'library 경로 Write/Edit 권한 등록 (절대경로 + additionalDirectories 포함)' 'Library path Write/Edit permissions registered (with absolute path + additionalDirectories)')"
  fi
fi

# --- Library Notion 연동 (선택) ---
echo ""
printf "$(msg 'Library를 Notion에도 연동할까요?' 'Sync Library to Notion?') [y/N]: "
read -r notion_lib </dev/tty

if [ "$notion_lib" = "y" ] || [ "$notion_lib" = "Y" ]; then
  # notion-library 스크립트 복사
  NOTION_LIB_SCRIPT="$CLAUDE_DIR/scripts/notion-library.sh"
  NOTION_LIB_CREATE="$CLAUDE_DIR/scripts/notion-library-create-db.sh"
  NOTION_LIB_MIGRATE="$CLAUDE_DIR/scripts/notion-library-migrate.sh"
  mkdir -p "$CLAUDE_DIR/scripts"
  cp "$SCRIPT_DIR/scripts/notion-library.sh" "$NOTION_LIB_SCRIPT"
  cp "$SCRIPT_DIR/scripts/notion-library-create-db.sh" "$NOTION_LIB_CREATE"
  cp "$SCRIPT_DIR/scripts/notion-library-migrate.sh" "$NOTION_LIB_MIGRATE"
  chmod +x "$NOTION_LIB_SCRIPT" "$NOTION_LIB_CREATE" "$NOTION_LIB_MIGRATE"

  # NOTION_TOKEN 확인
  NOTION_TOKEN=""
  for _envfile in "$HOME/.claude/.env" ${AI_WORKLOG_DIR:+"$AI_WORKLOG_DIR/.env"}; do
    if [ -f "$_envfile" ]; then
      _val=$(grep -E '^NOTION_TOKEN=' "$_envfile" 2>/dev/null | tail -1 | cut -d'=' -f2-)
      [ -n "$_val" ] && NOTION_TOKEN="$_val"
    fi
  done

  if [ -z "$NOTION_TOKEN" ]; then
    echo "  $(msg 'NOTION_TOKEN이 필요합니다.' 'NOTION_TOKEN is required.')"
    echo "  $(msg 'Notion 통합 페이지에서 Internal Integration Token을 발급받으세요.' 'Get an Internal Integration Token from Notion integrations page.')"
    printf "  NOTION_TOKEN: "
    read -r NOTION_TOKEN </dev/tty
    if [ -n "$NOTION_TOKEN" ]; then
      echo "NOTION_TOKEN=$NOTION_TOKEN" >> "$HOME/.claude/.env"
      echo "  $(msg '~/.claude/.env에 NOTION_TOKEN 저장' 'NOTION_TOKEN saved to ~/.claude/.env')"
    fi
  else
    echo "  $(msg 'NOTION_TOKEN 감지됨' 'NOTION_TOKEN detected')"
  fi

  if [ -n "$NOTION_TOKEN" ]; then
    echo ""
    echo "  $(msg 'Library DB를 어떻게 설정할까요?' 'How would you like to set up the Library DB?')"
    echo "    1) $(msg '새 DB 자동 생성 (Notion 페이지 ID 필요)' 'Create new DB automatically (Notion page ID required)')"
    echo "    2) $(msg '기존 DB ID 직접 입력' 'Enter existing DB ID')"
    printf "  $(msg '선택' 'Select') [1/2]: "
    read -r db_choice </dev/tty

    LIBRARY_NOTION_DB_ID=""
    if [ "$db_choice" = "1" ]; then
      echo "  $(msg 'DB를 생성할 Notion 페이지의 ID를 입력하세요.' 'Enter the Notion page ID where the DB will be created.')"
      echo "  $(msg '(페이지 URL의 마지막 32자리 또는 하이픈 포함 ID)' '(Last 32 characters of the page URL, or hyphenated ID)')"
      printf "  $(msg '페이지 ID' 'Page ID'): "
      read -r page_id </dev/tty
      if [ -n "$page_id" ]; then
        LIBRARY_NOTION_DB_ID=$(NOTION_TOKEN="$NOTION_TOKEN" bash "$NOTION_LIB_CREATE" "$page_id" 2>/dev/null) || true
        if [ -n "$LIBRARY_NOTION_DB_ID" ]; then
          echo "  $(msg 'DB 생성 완료' 'DB created'): $LIBRARY_NOTION_DB_ID"
        else
          echo "  $(msg 'DB 생성 실패. 나중에 수동으로 설정할 수 있습니다.' 'DB creation failed. You can configure it manually later.')"
        fi
      fi
    elif [ "$db_choice" = "2" ]; then
      printf "  Library Notion DB ID: "
      read -r LIBRARY_NOTION_DB_ID </dev/tty
    fi

    # settings.json에 LIBRARY_NOTION_DB_ID 추가
    if [ -n "$LIBRARY_NOTION_DB_ID" ] && command -v jq >/dev/null 2>&1; then
      jq --arg dbid "$LIBRARY_NOTION_DB_ID" '.env.LIBRARY_NOTION_DB_ID = $dbid' \
        "$SETTINGS" > "$SETTINGS.tmp.$$" && mv "$SETTINGS.tmp.$$" "$SETTINGS"
      echo "  $(msg 'settings.json에 LIBRARY_NOTION_DB_ID 등록' 'LIBRARY_NOTION_DB_ID registered in settings.json')"
      echo ""
      echo "  $(msg 'Notion 연동 완료! Library 저장 시 Notion에도 자동 동기화됩니다.' 'Notion sync enabled! Library entries will auto-sync to Notion.')"

      # 기존 library 파일이 있으면 마이그레이션 제안
      EXISTING_COUNT=$(find "$LIB_DIR/library" -name '*.md' -type f \
        ! -name '_template.md' ! -name 'index.md' 2>/dev/null | wc -l | tr -d ' ')
      if [ "$EXISTING_COUNT" -gt 0 ]; then
        echo ""
        printf "  $(msg "기존 library 파일 ${EXISTING_COUNT}개를 Notion에 마이그레이션할까요?" "Migrate ${EXISTING_COUNT} existing library files to Notion?") [y/N]: "
        read -r migrate_choice </dev/tty
        if [ "$migrate_choice" = "y" ] || [ "$migrate_choice" = "Y" ]; then
          LIBRARY_NOTION_DB_ID="$LIBRARY_NOTION_DB_ID" bash "$NOTION_LIB_MIGRATE" "$LIB_DIR"
        fi
      fi
    fi
  fi
fi

echo ""

# --- 프로젝트 디렉토리 스캔 ---
echo ""
echo "$(msg '로컬 프로젝트를 스캔하여 library에 등록할 수 있습니다.' 'You can scan local projects and register them in the library.')"
echo "$(msg '프로젝트가 있는 디렉토리를 입력하세요 (예: ~/programming).' 'Enter the directory containing your projects (e.g., ~/programming).')"
printf "$(msg '디렉토리 경로 [스킵하려면 Enter]' 'Directory path [Enter to skip]'): "
read -r project_root </dev/tty

if [ -n "$project_root" ]; then
  project_root="${project_root/#\~/$HOME}"
  if [ -d "$project_root" ]; then
    PROJECT_LIB="$LIB_DIR/library/projects/local"
    mkdir -p "$PROJECT_LIB"
    INDEX_FILE="$PROJECT_LIB/index.md"

    echo "# $(msg '로컬 프로젝트 디렉토리' 'Local Project Directory')" > "$INDEX_FILE"
    echo "" >> "$INDEX_FILE"
    echo "## $(msg '요약' 'Summary')" >> "$INDEX_FILE"
    echo "$(msg "$project_root 아래 활성 프로젝트 목록과 경로." "Active projects under $project_root.")" >> "$INDEX_FILE"
    echo "" >> "$INDEX_FILE"

    CUTOFF=$(date -v-30d +%Y-%m-%d 2>/dev/null || date -d '30 days ago' +%Y-%m-%d 2>/dev/null)
    for dir in "$project_root"/*/; do
      [ -d "$dir/.git" ] || continue
      name=$(basename "$dir")
      last=$(git -C "$dir" log -1 --format="%ai" 2>/dev/null | cut -d' ' -f1)
      [ -z "$last" ] && continue
      if [[ "$last" > "$CUTOFF" ]] || [[ "$last" = "$CUTOFF" ]]; then
        desc=$(head -5 "$dir/README.md" 2>/dev/null | grep -v '^#' | grep -v '^$' | grep -v '^<' | head -1)
        [ -z "$desc" ] && desc="$(msg '(설명 없음)' '(no description)')"
        echo "- \`$dir\` — $desc" >> "$INDEX_FILE"
      fi
    done

    # LIBRARY.md에 projects 카테고리 추가
    if ! grep -qF "## projects" "$LIB_DIR/LIBRARY.md" 2>/dev/null; then
      echo "" >> "$LIB_DIR/LIBRARY.md"
      echo "## projects" >> "$LIB_DIR/LIBRARY.md"
      echo "- [local](library/projects/local/index.md) — $(msg '로컬 프로젝트 디렉토리 및 경로' 'Local project directories and paths')" >> "$LIB_DIR/LIBRARY.md"
    fi

    # CLAUDE.md 목차에 projects 추가
    if grep -qF "### 목차" "$GLOBAL_CLAUDE" 2>/dev/null && ! grep -qF "projects:" "$GLOBAL_CLAUDE" 2>/dev/null; then
      python3 -c "import sys,re;p=sys.argv[1];s=open(p).read();open(p,'w').write(re.sub(r'^- projects:.*\n','',s,flags=re.M))" "$GLOBAL_CLAUDE" 2>/dev/null
      python3 - "$GLOBAL_CLAUDE" << 'PYEOF'
import sys
f = sys.argv[1]
lines = open(f).readlines()
inserted = False
for i in range(len(lines)-1, -1, -1):
    if lines[i].startswith("- ") and "### 목차" in ''.join(lines[max(0,i-10):i]):
        lines.insert(i+1, "- projects: local\n")
        inserted = True
        break
if inserted:
    open(f, 'w').writelines(lines)
PYEOF
    fi

    count=$(grep -c '^\- ' "$INDEX_FILE" 2>/dev/null || echo 0)
    echo "  $(msg "프로젝트 ${count}개 스캔 완료" "${count} projects scanned")"

    # git repo면 커밋
    if [ -d "$LIB_DIR/.git" ]; then
      git -C "$LIB_DIR" add -A
      git -C "$LIB_DIR" commit -q -m "feat: local project directory added" 2>/dev/null || true
      git -C "$LIB_DIR" push -q 2>/dev/null || true
    fi
  else
    echo "  $(msg "경고: $project_root 디렉토리 없음 — 스킵" "Warning: $project_root not found — skipped")"
  fi
fi

echo ""
echo "$(msg '완료.' 'Done.')"
echo "  library: ~/claude-library/library/"
echo "  index:   ~/claude-library/LIBRARY.md"
