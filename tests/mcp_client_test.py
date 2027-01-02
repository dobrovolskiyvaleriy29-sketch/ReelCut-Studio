"""Actual SDK stdio integration. Symlink/invalid revision/access tests."""
import asyncio, json, sys
from pathlib import Path
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
engine=Path(__file__).resolve().parents[1]/'engine'
bridge=Path(sys.argv[1]);mode=sys.argv[2]
async def main():
    argv=['-c','import sys; from pathlib import Path; sys.path.insert(0,sys.argv[1]); from reelcut_mcp import Bridge,make_server; make_server(Bridge(Path(sys.argv[2]))).run(transport="stdio")',str(engine),str(bridge)]
    params=StdioServerParameters(command=sys.executable,args=argv)
    async with stdio_client(params) as streams:
        async with ClientSession(*streams) as session:
            await session.initialize()
            tools=await session.list_tools()
            assert len(tools.tools)==7,tools
            async def call(name,args=None):
                result=await session.call_tool(name,args or {})
                if result.is_error:return {'error':True,'content':str(result.content)}
                return result.structured_content or json.loads(result.content[0].text)
            state=await call('get_active_project')
            if mode=='off':
                assert not state['active'],state
                print('PASS revoked MCP exposes no project');return
            assert state['active'],state
            if mode in ('applied','stale_or_invalid'):
                status=await call('get_proposal_status');assert status['status']==mode,status;print('PASS',mode);return
            rows=await call('read_transcript',{'offset':0,'limit':5});timeline=await call('read_timeline');candidates=await call('list_edit_candidates')
            assert rows['rows'] and timeline['clips'] and candidates['candidates']
            assert '/Users/' not in json.dumps(timeline) and '/tmp/' not in json.dumps(timeline)
            direct=next(x for x in candidates['candidates'] if x['action']=='accent')
            args={'session_id':state['session'],'revision':state['revision'],'candidate_ids':[direct['id']]}
            invalid=await call('preview_edit_plan',{**args,'revision':'wrong'})
            assert invalid.get('error'),invalid
            invalid=await call('preview_edit_plan',{**args,'candidate_ids':[999]})
            assert invalid.get('error'),invalid
            preview=await call('preview_edit_plan',args);assert preview['status']=='preview_only' and preview['edits'][0]['id']==direct['id']
            result=await call('submit_edit_plan',{**args,'goal':'Выдели слова в тестовом проекте'})
            assert result['status']=='awaiting_user_review',result
            dupe=await call('submit_edit_plan',{**args,'goal':'Выдели слова в тестовом проекте'})
            assert dupe['proposal_id']==result['proposal_id']
            status=await call('get_proposal_status');assert status['status']=='awaiting_user_review'
            print('PASS actual MCP stdio: seven tools, transcript, timing, invalid revision/ID, preview, idempotent queue')
asyncio.run(main())
