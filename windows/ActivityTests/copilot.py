"""Synthetic records matching the GitHub Copilot desktop app index and session events."""
from contextlib import closing
from datetime import datetime, timedelta, timezone
import json
import sqlite3
import uuid


def verify(home, read, check):
    check(read('sources')['valid'], 'independent source migration and native deep links')
    check(not read('copilot')['Connected'], 'missing desktop index stays disconnected')
    check(read('copilot-cancel') == {'canceled': True}, 'Copilot read honors cancellation')
    home.mkdir()
    root = home / 'session-state'
    db_path = home / 'data.db'
    now = datetime.now(timezone.utc) + timedelta(seconds=1)

    def ts(offset):
        return (now + timedelta(seconds=offset)).isoformat(timespec='milliseconds').replace('+00:00', 'Z')

    def sql(statement, *values):
        with closing(sqlite3.connect(db_path)) as db, db:
            db.execute(statement, values)

    sql('create table sessions(id,title,is_running,was_interrupted,execution_location,archived_at,updated_at)')
    sql('create table activity_items(session_id,activity_type,created_at)')
    main, archived, cloud = (str(uuid.uuid4()) for _ in range(3))
    for key, title, loc, archive in [(main, 'Test', 'local', None), (cloud, 'Cloud', 'remote', None),
                                     (archived, 'Archive', 'local', ts(0))]:
        sql('insert into sessions values(?,?,1,0,?,?,?)', key, title, loc, archive, ts(0))
    (root/main).mkdir(parents=True)
    path = root/main/'events.jsonl'

    def event(kind, offset=0, agent=False, partial=False, **data):
        record = dict(type=kind, id=str(uuid.uuid4()), timestamp=ts(offset), data=data)
        if agent:
            record['agentId'] = 'child'
        with path.open('ab') as stream:
            stream.write(json.dumps(record).encode() + (b'' if partial else b'\n'))

    def state(expected):
        result = read('copilot')
        check(result['Connected'], 'desktop index readable')
        observed = [(entry['Id'], entry['State']) for entry in result['Entries']]
        check(observed == ([(main, expected)] if expected else []), (observed, expected))
        if expected:
            check(result['Entries'][0]['Link'] == 'ghapp://sessions/' + main, 'indexed desktop session URI')

    state('Running')  # CLI-only sessions and archived/remote rows are excluded; log may not exist yet.
    event('user.message',interactionId='turn-1')
    event('permission.requested', requestId='A')
    event('user.message',interactionId='turn-1')
    event('permission.requested', requestId='B')
    event('tool.execution_start', toolName='ask_user', toolCallId='Q')
    event('permission.completed', requestId='unrelated')
    state('Approval')
    event('permission.completed', requestId='A')
    event('permission.completed', agent=True, requestId='B')
    state('Approval')
    event('permission.completed', requestId='B', partial=True)
    state('Approval')
    with path.open('ab') as file:
        file.write(b'\n')
    state('Reply')
    sql('update sessions set is_running=0 where id=?',main)
    sql('insert into activity_items values(?,?,?)', main, 'agent_asking', ts(1))
    state('Reply')
    event('tool.execution_complete', toolCallId='Q')
    state(None)
    event('assistant.message', 2, turnId='reply', phase='commentary', content='fixture', toolRequests=[])
    event('assistant.turn_end', 3, turnId='reply')
    sql('insert into activity_items values(?,?,?)', main, 'agent_idle', ts(4))
    state(None)
    event('assistant.message', 5, turnId='final', phase='final_answer', content='fixture', toolRequests=[])
    event('assistant.turn_end', 6, turnId='different')
    state(None)
    event('assistant.turn_end', 6, turnId='final')
    state(None)  # Previous idle activity belongs to an earlier answer.
    sql('insert into activity_items values(?,?,?)', main, 'agent_idle', ts(7))
    state('Done')
    event('user.message', 8)
    state('Done')  # The observed idle still confirms the preceding turn between polls.
    event('session.task_complete', 9, success=True)
    state('Done')
    sql('update sessions set was_interrupted=1 where id=?',main)
    state(None)
    sql('update sessions set was_interrupted=0 where id=?',main)
    event('user.message', 10)
    event('permission.requested', 11, requestId='C')
    event('session.error', 12)
    sql('insert into activity_items values(?,?,?)', main, 'agent_error', ts(13))
    state('Review')
    event('abort', 14)
    state(None)
    path.write_bytes(b'')
    event('user.message', -200)
    event('session.task_complete', -199, success=True)
    state(None)
    sql('update sessions set archived_at=? where id=?',ts(20),main)
    state(None)
