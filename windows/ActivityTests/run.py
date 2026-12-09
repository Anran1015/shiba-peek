"""Run the production Windows reader on isolated Codex/SQLite fixtures. Python 3 + .NET SDK 8+."""
import argparse
from contextlib import closing
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time
import uuid

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--dotnet',default=shutil.which('dotnet') or 'dotnet');args=parser.parse_args()
root=Path(__file__).resolve().parents[1]
checks=0
def check(value,why):
    global checks
    assert value,why
    checks+=1

with tempfile.TemporaryDirectory(prefix='shiba-activity-') as name:
    stage=Path(name);src=stage/'fixture';src.mkdir();home=stage/'codex';home.mkdir()
    env=dict(os.environ,DOTNET_CLI_HOME=str(stage/'dotnet-home'),DOTNET_NOLOGO='1',DOTNET_SKIP_FIRST_TIME_EXPERIENCE='1',DOTNET_CLI_TELEMETRY_OPTOUT='1')
    major=int(subprocess.check_output([args.dotnet,'--version'],cwd=src,env=env,text=True).strip().split('.')[0]);assert major>=8
    for p in (root/'Source/Activity.cs',root/'Source/CopilotActivityReader.cs',root/'Source/TaskSource.cs',root/'Source/PetLanguage.cs',root/'Source/TurnRequests.cs',root/'Source/CompletionLedger.cs',root/'ActivityTests/Fixture.cs'):shutil.copy2(p,src/p.name)
    (src/'NuGet.Config').write_text('<configuration><packageSources><clear/></packageSources></configuration>')
    (src/'Fixture.csproj').write_text('<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net%d.0</TargetFramework><OutputType>Exe</OutputType><NuGetAudit>false</NuGetAudit></PropertyGroup></Project>'%major)
    subprocess.run([args.dotnet,'build','Fixture.csproj','-c','Release','--nologo','-v:q'],cwd=src,env=env,check=True)
    active,done,failed,partial,untitled,child,hidden,answered,external,rawq=[str(uuid.uuid4()) for _ in range(10)]
    now=int(time.time());sessions=home/'sessions';sessions.mkdir();log=sessions/'current.jsonl';outside=stage/'outside.jsonl';raw=sessions/'question.jsonl'
    def call(typ, tool=None, cid=None, extra=None):
        payload={'type':typ}
        if tool is not None:payload['name']=tool
        if cid is not None:payload['call_id']=cid
        payload.update(extra or {});return json.dumps({'type':'response_item','payload':payload})
    old=call('function_call','request_permissions','call-previous')+'\n';log.write_text(old);offset=len(old.encode())
    outside.write_text(call('function_call','request_permissions','call-outside')+'\n');raw.write_text(call('function_call','functions.request_user_input','call-question')+'\n')
    catalog=home/'state_5.sqlite';history=home/'thread_history_1.sqlite';state=home/'.codex-global-state.sqlite'
    def sql(file,cmd,params=()):
        with closing(sqlite3.connect(file)) as db, db:
            db.execute(cmd,params)
    sql(catalog,'create table threads(id,title,cwd,archived,agent_path,attached_thread_parent_id,updated_at,rollout_path,name)')
    for i,title,roll,label in [(active,' old title ',log,' \n我的审批聊天\t'),(done,'success',None,None),(failed,'failure',None,None),(partial,'reply',None,None),(untitled,'\x00  ',None,'\t'),(child,'child',None,None),(hidden,'archived',None,None),(answered,'answered',None,None),(external,'outside',outside,None),(rawq,'raw question',raw,None)]:
        sql(catalog,'insert into threads values(?,?,NULL,?,NULL,?,?,?,?)',(i,title,int(i==hidden),active if i==child else None,now,str(roll) if roll else None,label))
    sql(history,'create table thread_turns(thread_id,turn_id,rollout_ordinal,status,started_at,rollout_byte_offset)');sql(history,'create table thread_items(thread_id,turn_id,item_id,item_type,item_json,rollout_ordinal)');sql(history,'create table thread_history_projection_state(thread_id primary key,next_rollout_ordinal)')
    for i,status in [(active,'inProgress'),(done,'completed'),(failed,'interrupted'),(partial,'inProgress'),(untitled,'inProgress'),(child,'inProgress'),(hidden,'inProgress'),(answered,'completed'),(external,'inProgress'),(rawq,'inProgress')]:
        sql(history,'insert into thread_turns values(?,"one",1,?,?,?)',(i,status,now*1000,offset if i==active else 0));sql(history,'insert into thread_history_projection_state values(?,4)',(i,))
    # Deliberately duplicate a GUID with different casing; it still contributes only one notification.
    sql(catalog,'insert into threads select upper(id),title,NULL,archived,NULL,NULL,updated_at-1,rollout_path,name from threads where id=?',(active,));sql(history,'insert into thread_turns select upper(thread_id),turn_id,rollout_ordinal,status,started_at,rollout_byte_offset from thread_turns where thread_id=?',(active,))
    sql(state,'create table settings(scope,key,value)');sql(state,'insert into settings values("global","electron-thread-read-state-v1",?)',(json.dumps({'version':1,'unreadByIdentity':{'id':{'local:test':[done,failed],'remote:test':[answered]}}}),))
    def ask(i):sql(history,'insert into thread_items values(?,"one","form","agentMessage",?,2)',(i,json.dumps({'questions':[{},{}]})))
    def answer(i,slot):
        body='<send_user_message_question_reply>'+json.dumps([{'questionItemId':json.dumps(['request_user_input_async','form',slot])}])+'</send_user_message_question_reply>'
        sql(history,'insert into thread_items values(?,"one",?,"userMessage",?,?)',(i,str(slot),json.dumps({'content':[{'type':'text','text':body}]}),3+slot))
    for i in [partial,answered]:ask(i);answer(i,0)
    answer(answered,1)
    events=home/'shiba-peek/events';events.mkdir(parents=True);event=events/(active+'.json')
    def hook(pending,**more):
        obj={'updated_at':now,'turn_id':'one','session_id':active,'pending':pending};obj.update(more);event.write_text(json.dumps(obj))
    def append(line,newline=True):
        with log.open('ab') as f:f.write((line+('\n' if newline else '')).encode())
    process=subprocess.Popen([args.dotnet,str(src/'bin/Release'/('net%d.0'%major)/'Fixture.dll'),str(home)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,env=env)
    def read(cmd='scan'):
        process.stdin.write(cmd+'\n');process.stdin.flush();return json.loads(process.stdout.readline())
    def snapshot():
        x=read();check(x['Connected'],'existing fixture remains connected');return {r['Id']:r for r in x['Entries']},x
    def is_active(expected):
        data,result=snapshot();check(data[active]['State']==expected,(data[active],expected));check(sum(r['Id']==active for r in result['Entries'])==1,'one row per session')
    try:
        data,x=snapshot();check(x['Attention']==3,'reply, failure and raw question');check(data[active]['State']=='Running' and data[active]['Title']=='我的审批聊天','name preferred, earlier turn outside range');check(data[untitled]['Title']=='','unnamed title remains available for localization');check(data[done]['State']=='Done' and data[failed]['State']=='Review','unread states');check(data[partial]['State']=='Reply' and data[rawq]['State']=='Reply','partial and native question');check(data[external]['State']=='Running','outside sessions ignored');check(not {answered,child,hidden}.intersection(data),'resolved, hidden and child absent')
        append(call('function_call','functions.exec_command','call-shell',{'arguments':'{"sandbox_permissions":"require_escalated"}'}));append(call('function_call','mcp__custom.request_permissions','mcp-call'));is_active('Running')
        hook({'mcp__codex_app__send_message_to_thread':'approval','shell':'approval'});is_active('Running')
        hook({'request_user_input':'input'});is_active('Running')
        hook({'call-sync':'input'});is_active('Reply');append(call('function_call_output',cid='call-sync'));is_active('Running')
        hook({'call-early':'inputAsync'});is_active('Reply');append(call('function_call_output',cid='call-early'));is_active('Reply')
        sql(history,'insert into thread_items values(?,"one","call-early","agentMessage",?,1)',(active,json.dumps({'questions':[{}]})))
        early='<send_user_message_question_reply>'+json.dumps([{'questionItemId':json.dumps(['request_user_input_async','call-early',0])}])+'</send_user_message_question_reply>'
        sql(history,'insert into thread_items values(?,"one","early-answer","userMessage",?,2)',(active,json.dumps({'content':[{'type':'text','text':early}]})))
        is_active('Running')
        hook({'request-not-a-tool-name':'approval'},approval_calls=['request-not-a-tool-name']);is_active('Approval');data,x=snapshot();check(x['Attention']==4 and x['Entries'][0]['State']=='Approval','approval counted once, ranked before reply')
        append(call('function_call_output',cid='unrelated'));is_active('Approval');append(call('function_call_output',cid='request-not-a-tool-name'));is_active('Running')
        hook({'call-wait':'approval'},turn_id='older');is_active('Running');hook({'call-wait':'approval'},updated_at=now-20);is_active('Running');hook({'call-wait':'approval'},session_id=done);is_active('Running')
        hook({'call-wait':'approval'});is_active('Approval');event.write_text('{');is_active('Running');event.unlink()
        ask(active);is_active('Reply');append(call('custom_tool_call','functions.request_permissions','call-A'),False);is_active('Reply');append('');is_active('Approval');append(call('function_call','requestPermissions','call-B'));append(call('custom_tool_call_output',cid='call-A'));is_active('Approval');append(call('function_call_output',cid='call-B'));is_active('Reply')
        hook({'call-A':'approval'});is_active('Reply');answer(active,0);answer(active,1);is_active('Running')
        hook({'call-live':'approval'});sql(history,'update thread_turns set status="completed" where thread_id=?',(active,));data,_=snapshot();check(active not in data,'completed turn ignores lingering approval');sql(history,'update thread_turns set status="inProgress" where thread_id=?',(active,));event.unlink()
        append(json.dumps({'type':'turn_context','payload':{'turn_id':'next'}}));append(call('function_call','request_permissions','call-next'));is_active('Running')
        check(read('cancel')=={'canceled':True},'pre-cancellation propagated');append(call('function_call','other','fake')*8000);check(read('cancel-during')=={'canceled':True},'in-flight cancellation propagated');is_active('Running')
        # Legacy projections may lack names, turn IDs, question items, byte offsets and start times.
        sql(history,'alter table thread_turns rename to old_turns');sql(history,'create table thread_turns(thread_id,rollout_ordinal,status)');sql(history,'insert into thread_turns select thread_id,rollout_ordinal,status from old_turns');sql(history,'drop table thread_items');sql(catalog,'alter table threads rename column name to old_name')
        hook({'call-legacy':'approval'},turn_id='',updated_at=now-21900);is_active('Running');hook({'call-legacy':'approval'},turn_id='');is_active('Approval');data,_=snapshot();check(data[active]['Title']=='old title','legacy title fallback')
        import completions
        completions.verify(home,read,check)
        import copilot
        copilot.verify(stage/'copilot',read,check)
        print('%s activity fixture assertions passed.'%checks)
    finally:
        process.stdin.close();process.wait(timeout=15);process.stdout.close()
