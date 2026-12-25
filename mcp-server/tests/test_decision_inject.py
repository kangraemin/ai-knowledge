"""SessionStart 결정 주입(hooks/decision_inject.py): 상태 거르기와 길이 상한."""
import json
import os
import subprocess
import sys
from pathlib import Path

HOOK = Path(__file__).resolve().parents[2] / 'hooks' / 'decision_inject.py'


def decision(root, scope, name, status=None):
    f = root / 'decisions' / scope / 'process' / f'{name}.md'
    f.parent.mkdir(parents=True, exist_ok=True)
    head = f'status: {status}\n' if status else ''
    f.write_text(f'---\ntype: Decision\n{head}---\n# {name}\n\n## Decision Outcome\n\nsummary of {name}\n')


def inject(tmp_path, limit=8000):
    repo = tmp_path / 'myrepo'
    repo.mkdir(exist_ok=True)
    subprocess.run(['git', 'init', '-q', str(repo)], check=True)
    env = {**os.environ, 'HOME': str(tmp_path), 'LIBRARY_ROOT': str(tmp_path / 'lib'),
           'DECISION_INJECT_BYTES': str(limit)}
    out = subprocess.run([sys.executable, str(HOOK)], input=json.dumps({'cwd': str(repo)}),
                         capture_output=True, text=True, env=env, check=True).stdout
    return json.loads(out)['hookSpecificOutput']['additionalContext']


def test_only_deprecated_and_superseded_are_skipped(tmp_path):
    for name, status in [('no-status', None), ('active-one', 'active'), ('stable-one', 'stable'),
                         ('old-one', 'deprecated'), ('replaced-one', 'superseded')]:
        decision(tmp_path / 'lib', '_global', name, status)
    text = inject(tmp_path)
    for name in ('no-status', 'active-one', 'stable-one'):
        assert f'/{name}.md' in text
    assert 'old-one' not in text and 'replaced-one' not in text
    assert 'decision_search' not in text.splitlines()[-1]


def test_limit_trims_global_before_repo(tmp_path):
    for i in range(5):
        decision(tmp_path / 'lib', 'myrepo', f'repo-{i}')
    for i in range(100):
        decision(tmp_path / 'lib', '_global', f'common-{i:03}')
    text = inject(tmp_path, 3000)
    assert len(text.encode()) <= 3000
    assert all(f'/repo-{i}.md' in text for i in range(5))
    shown = text.count('/common-')
    assert 0 < shown < 100
    last = text.splitlines()[-1]
    assert f'{100 - shown}건' in last and 'decision_search' in last
