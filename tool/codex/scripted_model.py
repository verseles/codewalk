"""Scripted Responses API for `record_codex.py`: the harness is the real Codex,
the model is this. A prompt picks its script with `SCRIPT:<name>`, or carries
one as `SCRIPT:raw <json steps>`. Usage: scripted_model.py <port>.
"""
import json,re,sys,time,threading
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
N=[0]
def msg(t,slow=0): return ('msg',t,slow)
def call(name,args,ns=None): return ('call',name,args,ns)
def reason(t): return ('reason',t)
def js(c): return ('custom','exec',c,'functions')
def cmd(c,y=10000): return js('const r = await tools.exec_command('+json.dumps({'cmd':c,'yield_time_ms':y})+'); text(r);')
PATCH='*** Begin Patch\n*** Update File: a.txt\n@@\n-hello\n+hello world\n*** End Patch\n'
S={
 'text':[[reason('Multiplying 17 by 23.'),msg('17*23 is **391**. Done.')]],
 'slow':[[msg(' '.join('word%d'%i for i in range(120)),0.1)]],
 'sh':[[cmd('touch made.txt && echo made')],[msg('command finished')]],
 'long':[[cmd('for i in 1 2 3 4 5 6 7 8; do echo tick $i; sleep 1; done',30000)],[msg('long finished')]],
 'bg':[[cmd('sleep 20; echo bgdone',500)],[msg('left it running')]],
 'patch':[[js('text(await tools.apply_patch('+json.dumps(PATCH)+'));')],[msg('patched')]],
 'ask':[[call('request_user_input',{'questions':[{'id':'q1','header':'Color','question':'Which color?','options':[{'label':'Red (Recommended)','description':'warm'},{'label':'Blue','description':'cool'}]}]},'functions')],[msg('thanks')]],
 'aska':[[call('request_user_input_async',{'questions':[{'title':'Which color?','options':['Red','Blue']}]},'functions')],[msg('asked, going on')]],
 'plan':[[js('await tools.update_plan('+json.dumps({'explanation':'two steps','plan':[{'step':'Read','status':'in_progress'},{'step':'Write','status':'pending'}]})+'); text("ok");')],[msg('planned')]],
 'fail':[[cmd('ls /nope-xyz')],[msg('it failed')]],
 'child':[[call('spawn_agent',{'task_name':'kid','message':'SCRIPT:slow','fork_turns':'none'},'collaboration')],[msg('child is working')]],
}
class H(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(s,*a): pass
    def do_GET(s): s.send_response(404); s.send_header('content-length','0'); s.end_headers()
    def do_POST(s):
        raw=s.rfile.read(int(s.headers.get('content-length',0)))
        if s.headers.get('content-encoding')=='zstd':
            import subprocess; raw=subprocess.run(['zstd','-dc'],input=raw,capture_output=True).stdout
        b=json.loads(raw); N[0]+=1; n=N[0]; inp=b.get('input',[]); name=None; step=0; extra=None
        for it in inp:
            if it.get('type')=='message' and it.get('role')=='user':
                for m in re.finditer(r'SCRIPT:(\w+)(?:\s+(\[.*\]))?',' '.join(c.get('text','') for c in it.get('content',[]) if isinstance(c,dict))): name=m.group(1); step=0; extra=m.group(2)
            elif it.get('type') in('function_call_output','custom_tool_call_output'): step+=1
        if name=='error':
            e=json.dumps({'error':{'message':'scripted failure','type':'invalid_request_error','code':'scripted'}}).encode(); s.send_response(400); s.send_header('content-type','application/json'); s.send_header('content-length',str(len(e))); s.end_headers(); s.wfile.write(e); return
        s.send_response(200); s.send_header('content-type','text/event-stream'); s.send_header('connection','close'); s.end_headers()
        q=[0]
        def ev(t,**k):
            q[0]+=1; s.wfile.write(f'event: {t}\ndata: {json.dumps({"type":t,"sequence_number":q[0],**k})}\n\n'.encode()); s.wfile.flush()
        rid='resp_%d'%n; out=[]
        sc=S.get(name or 'slow',[[msg('no script '+str(name))]]); 
        if name=='raw': sc=json.loads(extra)
        todo=sc[min(step,len(sc)-1)]
        try:
            ev('response.created',response={'id':rid,'status':'in_progress','output':[]})
            for i,o in enumerate(todo):
                iid='%s_%d_%d'%({'msg':'msg','reason':'rs','call':'fc','custom':'ctc'}[o[0]],n,i)
                if o[0]=='msg':
                    it={'type':'message','id':iid,'role':'assistant','status':'in_progress','content':[]}; ev('response.output_item.added',output_index=i,item=it)
                    ev('response.content_part.added',output_index=i,item_id=iid,content_index=0,part={'type':'output_text','text':'','annotations':[]})
                    for w in re.findall(r'\S+\s*',o[1]): ev('response.output_text.delta',output_index=i,item_id=iid,content_index=0,delta=w); time.sleep((o[2] if len(o)>2 else 0) or .01)
                    it={**it,'status':'completed','content':[{'type':'output_text','text':o[1],'annotations':[]}]}
                elif o[0]=='reason':
                    ev('response.output_item.added',output_index=i,item={'type':'reasoning','id':iid,'summary':[]}); ev('response.reasoning_summary_part.added',output_index=i,item_id=iid,summary_index=0,part={'type':'summary_text','text':''})
                    for w in re.findall(r'\S+\s*',o[1]): ev('response.reasoning_summary_text.delta',output_index=i,item_id=iid,summary_index=0,delta=w)
                    it={'type':'reasoning','id':iid,'summary':[{'type':'summary_text','text':o[1]}]}
                elif o[0]=='call':
                    it={'type':'function_call','id':iid,'call_id':'call_%d_%d'%(n,i),'name':o[1],'arguments':json.dumps(o[2]),'status':'completed'}
                    if len(o)>3 and o[3]: it['namespace']=o[3]
                    ev('response.output_item.added',output_index=i,item={**it,'arguments':'','status':'in_progress'})
                else:
                    it={'type':'custom_tool_call','id':iid,'call_id':'call_%d_%d'%(n,i),'name':o[1],'input':o[2],'status':'completed',**({'namespace':o[3]} if len(o)>3 else {})}; ev('response.output_item.added',output_index=i,item={**it,'input':'','status':'in_progress'})
                ev('response.output_item.done',output_index=i,item=it); out.append(it)
            ev('response.completed',response={'id':rid,'status':'completed','output':out,'usage':{'input_tokens':1000,'input_tokens_details':{'cached_tokens':400},'output_tokens':50,'output_tokens_details':{'reasoning_tokens':10},'total_tokens':1050}})
        except (BrokenPipeError,ConnectionResetError): pass
        s.close_connection=True
ThreadingHTTPServer(('127.0.0.1',int(sys.argv[1])),H).serve_forever()
