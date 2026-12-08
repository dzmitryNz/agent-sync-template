import datetime, json, os, pathlib, sys, tempfile, unittest

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import sweep

HOME_KEY = str(sweep.HOME).replace('/', '-')
NOW = datetime.datetime(2026, 10, 24, 12, 0)


def human(text, ts='2026-10-23T10:00'):
    return {'type': 'user', 'promptSource': 'typed', 'timestamp': ts,
            'message': {'role': 'user', 'content': text}}


def tool_result(ts='2026-10-23T10:01'):
    return {'type': 'user', 'timestamp': ts, 'message': {'role': 'user', 'content': [
        {'type': 'tool_result', 'tool_use_id': 'x', 'content': 'ok'}]}}


def say(text, ts='2026-10-23T10:02', sidechain=False):
    return {'type': 'assistant', 'timestamp': ts, 'isSidechain': sidechain,
            'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': text}]}}


def touch(path, day):
    t = datetime.datetime(2026, 10, day, 12).timestamp()
    os.utime(path, (t, t))


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.projects = self.tmp / 'projects'
        self.since = (NOW - datetime.timedelta(days=7)).timestamp()

    def session(self, records, name='s1', project=HOME_KEY + '-notes', day=23):
        d = self.projects / project
        d.mkdir(parents=True, exist_ok=True)
        p = d / f'{name}.jsonl'
        p.write_text(''.join(json.dumps(r) + '\n' for r in records))
        touch(p, day)
        return p

    def scan(self):
        return sweep.scan_sessions(self.projects, self.since)

    def kinds(self):
        return sorted(f['kind'] for f in self.scan())


class Sessions(Base):
    def test_open_question_at_the_end_is_reported(self):
        self.session([human('fix the pot'), tool_result(), say('Done.\n\nHow many drumsticks were in the batch?')])
        found = self.scan()
        self.assertEqual([f['kind'] for f in found], ['open_question'])
        self.assertIn('How many drumsticks', found[0]['text'])
        self.assertEqual(found[0]['project'], 'notes')
        self.assertEqual(found[0]['first_prompt'], 'fix the pot')

    def test_answered_question_is_not_reported(self):
        self.session([human('a'), say('Which one?'), human('the first', '2026-10-23T11:00'), say('Done.', '2026-10-23T11:01')])
        self.assertEqual(self.kinds(), [])

    def test_tool_result_is_not_a_human_reply(self):
        self.session([human('a'), say('Run it?'), tool_result('2026-10-23T10:05')])
        self.assertEqual(self.kinds(), ['open_question'])

    def test_question_only_in_the_middle_of_the_last_reply_is_ignored(self):
        self.session([human('a'), say('Why? Because of the cache.\n\nFixed and pushed.')])
        self.assertEqual(self.kinds(), [])

    def test_sidechain_text_is_ignored(self):
        self.session([human('a'), say('Done.'), say('Subagent asks: continue?', '2026-10-23T10:03', sidechain=True)])
        self.assertEqual(self.kinds(), [])

    def test_subagent_files_are_skipped(self):
        p = self.session([human('a'), say('Done?')])
        sub = p.parent / 's1' / 'subagents'
        sub.mkdir(parents=True)
        (sub / 'agent-1.jsonl').write_text(p.read_text())
        self.assertEqual(self.kinds(), ['open_question'])

    def test_sessions_without_typed_prompts_are_skipped(self):
        self.session([{'type': 'user', 'timestamp': 't', 'message': {'role': 'user', 'content': '/usage'}}, say('Continue?')])
        self.assertEqual(self.kinds(), [])

    def test_sessions_older_than_the_window_are_skipped(self):
        self.session([human('a'), say('Continue?')], day=10)
        self.assertEqual(self.kinds(), [])

    def test_abandoned_session_is_reported(self):
        self.session([human('a'), say('Done.'), human('now also fix the cron', '2026-10-23T11:00'), tool_result('2026-10-23T11:01')])
        found = self.scan()
        self.assertEqual([f['kind'] for f in found], ['abandoned'])
        self.assertIn('fix the cron', found[0]['text'])

    def test_deferral_marker_in_a_human_turn(self):
        self.session([human('the database backup can be done later'), say('OK.'), human('ok', '2026-10-23T11:00'), say('Done.', '2026-10-23T11:01')])
        found = self.scan()
        self.assertEqual([(f['kind'], f['who']) for f in found], [('later', 'user')])
        self.assertIn('backup', found[0]['text'])

    def test_marker_inside_a_word_does_not_count(self):
        self.session([human('the ceiling is painted, nothing is left'), say('OK.')])
        self.assertEqual(self.kinds(), [])

    def test_system_turns_are_not_human(self):
        note = {**human('<task-notification> later </task-notification>', '2026-10-23T11:00'), 'promptSource': 'system'}
        self.session([human('a'), say('Merge it?'), note])
        self.assertEqual(self.kinds(), ['open_question'])

    def test_marker_inside_pasted_content_is_ignored(self):
        self.session([human('<pasted_content id="1">[REVIEW RESULT] fix it later</pasted_content> check this'), say('OK.')])
        self.assertEqual(self.kinds(), [])

    def test_agent_request_sessions_are_skipped(self):
        self.session([human('<pasted_content id="1">[DEV REQUEST] Plan: x</pasted_content>'), say('Done. Should I push?')])
        self.assertEqual(self.kinds(), [])

    def test_question_mark_must_end_the_last_line(self):
        self.session([human('a'), say('Open `/orders?drill=1` to see it.')])
        self.assertEqual(self.kinds(), [])

    def test_question_is_the_last_line(self):
        self.session([human('a'), say('Long report.\n\n**Should I push?**')])
        self.assertEqual(self.scan()[0]['text'], '**Should I push?**')

    def test_deferred_text_is_cut_around_the_marker(self):
        self.session([human('y' * 1000 + ' we will do it later ' + 'z' * 1000), say('OK.')])
        text = self.scan()[0]['text']
        self.assertIn('do it later', text)
        self.assertLessEqual(len(text), sweep.MAX_TEXT + 2)

    def test_agent_postpones_work(self):
        for text in ('This needs a separate task.', 'Open ideas for later: lint.', 'Better as a separate ticket.',
                     'It is not dangerous, and it can be aligned later.', 'I wrote them into the plan as a follow-up.',
                     'Suggest a separate PR.', 'Out of scope for now.'):
            with self.subTest(text=text):
                self.session([human('a'), say(text)], name=str(abs(hash(text))))
        found = [f for f in self.scan() if f['kind'] == 'later']
        self.assertEqual(len(found), 7)
        self.assertEqual({f['who'] for f in found}, {'agent'})

    def test_later_as_plain_time_word_is_not_a_deferral(self):
        for text in ('Later Bob is blocked and the card comes back.', 'a later message from the other side',
                     'the later pipeline run can fail'):
            with self.subTest(text=text):
                self.session([human('a'), say(text)], name=str(abs(hash(text))))
        self.assertEqual([f for f in self.scan() if f['kind'] == 'later'], [])

    def test_same_deferral_repeated_in_a_session_is_reported_once(self):
        self.session([human('a'), say('This is a separate task.'), human('b', '2026-10-23T11:00'), say('This is a separate task.', '2026-10-23T11:01')])
        self.assertEqual(len([f for f in self.scan() if f['kind'] == 'later']), 1)

    def test_relayed_agent_messages_in_user_turns_are_skipped(self):
        for text in ('[DEV NOTE] Follow-up: PR body patched', 'From: host-b:w89:p1. Follow-up on the catalog'):
            with self.subTest(text=text):
                self.session([human(text), say('OK.')], name=str(abs(hash(text))))
        self.assertEqual([f for f in self.scan() if f['kind'] == 'later'], [])

    def test_long_texts_are_cut(self):
        self.session([human('a'), say('x' * 2000 + '\nOK?')])
        self.assertLessEqual(len(self.scan()[0]['text']), sweep.MAX_TEXT + 1)


class Parked(Base):
    def test_only_open_items(self):
        f = self.tmp / 'parked.md'
        f.write_text('# Parked\n\n- [ ] 2026-10-20 notes: fix cron (session x)\n- [x] 2026-10-19 acme: old thing\ntext\n')
        self.assertEqual(sweep.parked_items(f), ['2026-10-20 notes: fix cron (session x)'])

    def test_missing_file(self):
        self.assertEqual(sweep.parked_items(self.tmp / 'nope.md'), [])


class Plans(Base):
    def test_unchecked_items_of_recent_plans(self):
        plans = self.tmp / 'plans'
        (plans / 'completed').mkdir(parents=True)
        recent = plans / 'a.md'
        recent.write_text('# A\n- [x] done\n- [ ] **API** — write tests\n  - [ ] nested\n')
        touch(recent, 22)
        old = plans / 'b.md'
        old.write_text('- [ ] stale\n')
        touch(old, 1)
        done = plans / 'completed' / 'c.md'
        done.write_text('- [ ] leftover\n')
        touch(done, 23)
        found = sweep.plan_items(plans, self.since)
        self.assertEqual([(p['plan'], p['open'], p['items']) for p in found],
                         [('a.md', 2, ['**API** — write tests', 'nested'])])


class OtherHosts(Base):
    def meta(self, host, sid, last_prompt, last_seen='2026-10-23T10:00:00Z'):
        d = self.tmp / 'meta' / host
        d.mkdir(parents=True, exist_ok=True)
        (d / f'{sid}.json').write_text(json.dumps({
            'session_id': sid, 'host': host, 'cwd': str(sweep.HOME / 'notes'), 'first_prompt': 'start',
            'last_prompt': last_prompt, 'last_seen': last_seen}))

    def test_marker_in_last_prompt_of_other_hosts_only(self):
        self.meta('host-b', 'a', 'push it, the rest later')
        self.meta('host-b', 'b', 'all done, thanks')
        self.meta('host-b', 'c', 'later: rotate keys', last_seen='2026-10-01T10:00:00Z')
        self.meta('host-a', 'd', 'finish it later')
        found = sweep.other_host_sessions(self.tmp / 'meta', 'host-a', self.since)
        self.assertEqual([(f['host'], f['text']) for f in found], [('host-b', 'push it, the rest later')])


if __name__ == '__main__':
    unittest.main()
