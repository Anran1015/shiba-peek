"""Transitions in the real SQLite reader and the UI's persistent completion ledger."""
from contextlib import closing
import json
from pathlib import Path
import sqlite3
import time
import uuid


def verify(home, read, check):
    catalog = home/'state_5.sqlite'; history = home/'thread_history_1.sqlite'; global_state = home/'.codex-global-state.sqlite'
    def sql(file, statement, params=()):
        with closing(sqlite3.connect(file)) as db:
            with db: db.execute(statement, params)
    sql(catalog, 'DELETE FROM threads');sql(history,'DROP TABLE thread_turns')
    sql(history,'CREATE TABLE thread_turns(thread_id,turn_id,rollout_ordinal,status,started_at,completed_at)')
    sql(history,'CREATE TABLE thread_items(thread_id,turn_id,item_id,item_type,item_json,rollout_ordinal)')
    ids={label:str(uuid.uuid4()) for label in ('read','unread','work','err','new','old','ask')}
    old=int(time.time()*1000)-86400000
    def chat(label):
        sql(catalog,'INSERT INTO threads(id,title,cwd,archived,agent_path,attached_thread_parent_id,updated_at,rollout_path,old_name) VALUES(?,?,NULL,0,NULL,NULL,?,NULL,NULL)',(ids[label],label,int(time.time())))
    def turn(label,ordinal,status,end=None,turn_id=None):
        sql(history,'INSERT INTO thread_turns VALUES(?,?,?,?,?,?)',(ids[label],turn_id or 't'+str(ordinal),ordinal,status,(end or old)-30000,end))
    def unread(*labels):
        sql(global_state,'UPDATE settings SET value=?',(json.dumps({'version':1,'unreadByIdentity':{'id':{'local:test':[ids[name] for name in labels]}}}),))
    def rows(cmd='visible'):
        x=read(cmd); lookup={e['Title']:e['State'] for e in x['Entries']}
        check(len(lookup)==len(x['Entries']),'one row per chat');return lookup,x['Pending']
    for name in ('read','unread','work','err','ask'):chat(name)
    turn('read',1,'completed',old);turn('unread',1,'completed',old);turn('work',1,'inProgress');turn('err',1,'failed',old);turn('ask',1,'completed',old)
    sql(history,'INSERT INTO thread_items VALUES(?,"t1","q","agentMessage",?,1)',(ids['ask'],json.dumps({'questions':[{}]})))
    unread('unread','err','ask');r,n=rows()
    check(n==1 and 'read' not in r and r['unread']=='Done','first enable ignores old read successes and seeds unread success only')
    check(r['err']=='Review' and r['ask']=='Reply' and r['work']=='Running','failure and pending questions stay actionable')
    unread();r,n=rows();check(n==1 and r['unread']=='Done','opening / reading the Codex chat does not acknowledge the pet reminder')
    turn('unread',2,'inProgress');r,n=rows();check(n==1 and r['unread']=='Done','green takes priority over a newer running turn in the same chat')
    event=home/'shiba-peek/events'/(ids['unread']+'.json');event.write_text(json.dumps({'updated_at':time.time(),'turn_id':'t2','pending':{'call-confirm':'approval'}}));r,n=rows();check(n==1 and r['unread']=='Approval','approval temporarily outranks a retained success')
    r,n=rows('open');check(n==1 and r['unread']=='Approval','opening an approval row cannot acknowledge its hidden earlier completion');rows('close');event.unlink()
    finished=int(time.time()*1000);turn('read',2,'completed',finished);turn('read',3,'inProgress');r,n=rows();check(n==2 and r['read']=='Done','successful, already-read turn between polls observed while its next turn is running')
    for ord in (4,5):turn('read',ord,'completed',finished+ord)
    r,n=rows('restart');check(n==2 and r['read']=='Done','multiple successes in one chat coalesce across restart')
    r,n=rows('offline');check(n==2 and r['unread']=='Done' and r['read']=='Done','retained reminders survive a disconnected restart')
    r,n=rows('hidden');check(n==2,'unpresented task list must not dismiss anything');rows('close')
    r,n=rows('open');check(n==0 and r['read']=='Done' and r['unread']=='Done','opening acknowledges the displayed completions and keeps both rows')
    r,n=rows('card');check(n==0 and r['read']=='Done' and r['unread']=='Done','polling preserves rows on this presentation')
    r,n=rows('visible');check(n==0 and r['unread']=='Running','badge uncovers live running work immediately')
    rows('close');r,n=rows('open');check(n==0 and r['unread']=='Running' and 'read' not in r,'next opening does not replay already-presented rows');rows('close')
    unread('unread','read');r,n=rows('restart');check(n==0 and 'read' not in r,'persistent acknowledgement prevents unread redelivery')
    sql(history,'UPDATE thread_turns SET completed_at=completed_at+10000 WHERE thread_id=? AND turn_id="t5"',(ids['read'],));r,n=rows();check(n==0,'timestamp changes for same stable turn do not notify again')
    turn('read',6,'completed',finished+20000);unread();r,n=rows();check(n==1 and r['read']=='Done','different successful turn after presentation is offered again')
    r,n=rows('old-view');check(n==1 and r['read']=='Done','old presentation does not consume an unseen new turn')
    for label,stamp in [('old',old),('new',int(time.time()*1000))]:chat(label);turn(label,1,'completed',stamp)
    r,n=rows();check(n==2 and 'old' not in r and r['new']=='Done','newly encountered read chat qualifies by actual completion time, not first observation')
    sql(history,'DELETE FROM thread_turns WHERE thread_id=? AND turn_id="t6"',(ids['read'],));r,n=rows('open');check(n==0,'older source record cannot replace the retained newest success');rows('close')
    sql(history,'ALTER TABLE thread_turns RENAME COLUMN turn_id TO obsolete_turn_id');sql(history,'ALTER TABLE thread_turns RENAME COLUMN completed_at TO obsolete_completed_at')
    turn_sql='INSERT INTO thread_turns VALUES(?,NULL,?,"completed",?,NULL)'
    sql(history,turn_sql,(ids['read'],7,finished));r,n=rows();check(n==1 and r['read']=='Done',('legacy ordinal-only completion after cleared ID-based turn',n,r))
    rows('open');rows('close');r,n=rows('restart');check(n==0,'legacy success remains cleared after restart')
    sql(history,turn_sql,(ids['read'],8,finished));r,n=rows();check(n==1,'next legacy ordinal with identical timestamp is independently eligible')

    rows('open'); sql(history,turn_sql,(ids['read'],9,finished));r,n=rows('card')
    check(n==0 and r['read']=='Done','new success actually displayed while the task list stays open is also acknowledged')
    rows('close');r,n=rows('open');check(n==0 and 'read' not in r,'closing the second presentation drops only its transient rows');rows('close')
    sql(history,turn_sql,(ids['read'],10,finished));r,n=rows('hidden');check(n==1 and r['read']=='Done','a new completion behind a hidden list remains pending')
    r,n=rows('restart');check(n==1 and r['read']=='Done','unshown new completion survives restart')
