#!/usr/bin/env python3
"""Finds postponed work of the last N days: do-later side tasks, open plan items,
sessions that ended on an open question or were abandoned, "later" in user turns.

Transcripts weigh hundreds of MB a week, so the model reads only this short output.
Only this host has transcripts; other hosts are seen through agent-sync session metadata.
"""
import argparse, datetime, json, os, pathlib, re, socket, sys

HOME = pathlib.Path.home()
PROJECTS = HOME / '.claude/projects'
PLANS = HOME / '.claude/plans'
META = HOME / '.agent-sync/sessions'
MAX_TEXT = 300

# Phrases that put work off, said by the user or the agent. A bare "later" is mostly a time
# word ("a later message"), so it needs a verb or "for".
LATER = re.compile(
    r'(?<!\w)('
    r'for later|(can|could|will|should|to) be \w+ later|'
    r'(do|fix|handle|align|revisit|rerun|deal with|check|add|address|look at|clean up)(\s+\S+){0,4}?\s+later|'
    r'separate (task|PR|ticket|issue)s?|follow-?ups?|out of scope|next time|todo'
    r')(?!\w)', re.I)
# The user's own short "later" counts even without a verb.
LATER_USER = re.compile(LATER.pattern[:-len(r')(?!\w)')] + r'|later)(?!\w)', re.I)
OPEN_ITEM = re.compile(r'^\s*- \[ \] (.+)$')
HUMAN_SOURCES = {'typed', 'suggestion_accepted'}   # 'system' = task notifications, other sessions
PASTED = re.compile(r'<pasted_content\b.*?(</pasted_content>|$)', re.S)
# Sessions of herdr role agents: their open ends go back to the requesting session.
# A message another agent relayed into this pane, typed as a user turn.
RELAYED = re.compile(r'^\s*(\[[A-Z][A-Z ]+\]|From: )')
AGENT_REQUEST = re.compile(r'\[(DEV|REVIEW|DB|QA|PM|LOGS|DEVOPS|CLEANER|DOCS) REQUEST\]')


def cut(text, keep_end=False):
    text = ' '.join(text.split())
    if len(text) <= MAX_TEXT:
        return text
    return '…' + text[-MAX_TEXT:] if keep_end else text[:MAX_TEXT] + '…'


def _text(content):
    if isinstance(content, str):
        return content
    return '\n'.join(b.get('text', '') for b in content or [] if b.get('type') == 'text')


def _events(path):
    """(kind, timestamp, text, cwd): 'H' = typed human turn, 'A' = main-thread assistant text."""
    out = []
    with path.open(errors='replace') as fh:
        lines = list(fh)
    for line in lines:
        try:
            o = json.loads(line)
        except ValueError:
            continue
        if o.get('isSidechain'):
            continue
        t = o.get('type')
        if t == 'user' and o.get('promptSource') in HUMAN_SOURCES:
            kind = 'H'
        elif t == 'assistant':
            kind = 'A'
        else:
            continue
        text = _text(o.get('message', {}).get('content')).strip()
        if text:
            out.append((kind, o.get('timestamp', '')[:16], text, o.get('cwd')))
    return out


def _project(path, cwd):
    if cwd:
        return cwd.removeprefix(str(HOME) + '/').strip('/') or cwd
    return path.parent.name.removeprefix(str(HOME).replace('/', '-') + '-').replace('-', '/')


def _last_line_question(text):
    """The last line when it ends with '?' (markdown marks aside), else None."""
    lines = [l.strip() for l in text.strip().splitlines() if l.strip()]
    if lines and lines[-1].rstrip('*_`) ').endswith('?'):
        return lines[-1]
    return None


def scan_sessions(projects, since, exclude=(), key=None):
    found = []
    for path in sorted(projects.glob('*/*.jsonl')):
        if key and not path.parent.name.startswith(key):
            continue
        if path.stem in exclude or path.stat().st_mtime < since:
            continue
        ev = _events(path)
        humans = [i for i, e in enumerate(ev) if e[0] == 'H']
        if not humans or AGENT_REQUEST.search(ev[humans[0]][2]):
            continue
        cwd = next((e[3] for e in ev if e[3]), None)
        base = {'project': _project(path, cwd), 'session': path.stem, 'first_prompt': cut(ev[humans[0]][2])}
        seen = set()
        for kind, date, text, _ in ev:
            own = ' '.join(PASTED.sub('', text).split())
            if kind == 'H' and RELAYED.match(own):
                continue
            m = (LATER_USER if kind == 'H' else LATER).search(own)
            dedup = own[m.start():m.start() + 60].lower() if m else None
            if not m or dedup in seen:
                continue
            seen.add(dedup)
            start = max(0, m.start() - MAX_TEXT // 2)
            found.append({**base, 'kind': 'later', 'who': 'user' if kind == 'H' else 'agent', 'date': date,
                          'text': ('…' if start else '') + cut(own[start:])})
        last_h = humans[-1]
        replies = [e for e in ev[last_h + 1:] if e[0] == 'A']
        if not replies:
            found.append({**base, 'kind': 'abandoned', 'date': ev[last_h][1], 'text': cut(ev[last_h][2])})
        elif q := _last_line_question(replies[-1][2]):
            found.append({**base, 'kind': 'open_question', 'date': replies[-1][1], 'text': cut(q, keep_end=True)})
    return found


def project_key(cwd):
    """Nearest ancestor of cwd whose memory dir has a do-later.md: its projects/ key, else None.
    PROJECT_KEY (from bin/lib/project-env.sh) is the fallback for a cwd outside the project root."""
    for d in [cwd, *cwd.parents]:
        key = str(d).replace('/', '-')
        if (PROJECTS / key / 'memory/do-later.md').exists():
            return key
    env_key = os.environ.get('PROJECT_KEY')
    if env_key and (PROJECTS / env_key / 'memory/do-later.md').exists():
        return env_key
    return None


def parked_items(path):
    if not path.exists():
        return []
    return [m.group(1).strip() for l in path.read_text().splitlines() if (m := OPEN_ITEM.match(l))]


def plan_items(plans, since, limit=3):
    found = []
    for path in sorted(plans.glob('*.md'), key=lambda p: -p.stat().st_mtime):
        if path.stat().st_mtime < since:
            continue
        items = [m.group(1).strip() for l in path.read_text(errors='replace').splitlines() if (m := OPEN_ITEM.match(l))]
        if items:
            found.append({'plan': path.name, 'open': len(items), 'items': items[:limit]})
    return found


def other_host_sessions(meta, this_host, since):
    found = []
    for path in sorted(meta.glob('*/*.json')):
        if path.parent.name == this_host:
            continue
        try:
            m = json.loads(path.read_text())
            seen = datetime.datetime.fromisoformat(m['last_seen'].replace('Z', '+00:00')).timestamp()
        except (ValueError, KeyError):
            continue
        prompt = m.get('last_prompt') or ''
        if seen >= since and LATER_USER.search(prompt):
            found.append({'host': path.parent.name, 'project': _project(path, m.get('cwd')), 'cwd': m.get('cwd'),
                          'session': m.get('session_id'), 'date': m['last_seen'][:16],
                          'first_prompt': cut(m.get('first_prompt') or ''), 'text': cut(prompt)})
    return found


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--days', type=int, default=7)
    ap.add_argument('--exclude', action='append', default=[], help='session id to skip (the current one)')
    ap.add_argument('--all', action='store_true', help='also plans, unanswered questions, abandoned sessions')
    ap.add_argument('--host', default=socket.gethostname(), help='this host name in agent-sync sessions/')
    ap.add_argument('--everything', action='store_true',
                    help='every project do-later file and all sessions, whatever the cwd')
    a = ap.parse_args(argv)
    since = (datetime.datetime.now() - datetime.timedelta(days=a.days)).timestamp()
    # Show only the cwd's project: work sessions must not see personal items, and the other way round.
    key = None if a.everything else project_key(pathlib.Path.cwd())
    if not key and not a.everything:
        sys.exit('No do-later.md in the memory dir of this folder or its parents; run from a project, set PROJECT_KEY or pass --everything.')
    files = [PROJECTS / key / 'memory/do-later.md'] if key else sorted(PROJECTS.glob('*/memory/do-later.md'))

    print(f'# Deferred work, last {a.days} days' + (f' (project {key})' if key else '') + '\n')
    for f in files:
        print(f'## Do later ({str(f).replace(str(HOME), "~")})')
        for item in parked_items(f):
            print(f'- {item}')
    sessions = scan_sessions(PROJECTS, since, set(a.exclude), key)
    line = lambda f: f"- [{f['project']}] {f['date']} {f['session'][:8]} «{f['first_prompt'][:80]}»: {f['text']}"
    for who, title in (('agent', 'Agent put off (separate task, follow-up, for later)'),
                       ('user', 'User put off (later, follow-up, separate task)')):
        print(f'\n## {title}')
        for f in sorted((f for f in sessions if f['kind'] == 'later' and f['who'] == who),
                        key=lambda f: (f['project'], f['date'])):
            print(line(f))
    print(f'\n## Other hosts (agent-sync metadata, last user prompt only)')
    for f in other_host_sessions(META, a.host, since):
        if key and not (f['cwd'] or '').replace('/', '-').startswith(key):
            continue
        print(f"- [{f['host']} {f['project']}] {f['date']} {f['session'][:8]} «{f['first_prompt'][:80]}»: {f['text']}")
    if not a.all:
        return
    print('\n## Plans with open items')
    for p in plan_items(PLANS, since):
        # Plans are named <project>-<task>.md; in project mode keep only this project's.
        if key and not p['plan'].startswith(key.rsplit('-', 1)[-1] + '-'):
            continue
        print(f"- {p['plan']}: {p['open']} open: " + ' | '.join(cut(i)[:100] for i in p['items']))
    for kind, title in (('open_question', 'Sessions that ended on a question to the user'),
                        ('abandoned', 'Sessions where the last user turn got no answer')):
        print(f'\n## {title}')
        for f in sorted((f for f in sessions if f['kind'] == kind), key=lambda f: (f['project'], f['date'])):
            print(line(f))

if __name__ == '__main__':
    sys.exit(main())
