import sys, tempfile, os
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
from core import *
from script_takes import script_groups,preserve_sentence_pauses
from takes import select
def make(text,start):
    return [dict(word=t,start=start+k*.34,end=start+k*.34+.25,conf=.94) for k,t in enumerate(text.split())]
def clip(path,index,a,b,at=None):
    st=path.stat()
    return dict(path=str(path),index=index,original=a,at=a if at is None else at,n=b-a,start=0,offset=0,z=1.,gain=1.,stamp=[st.st_size,st.st_mtime_ns])
def main():
    script='Сегодня мы покажем квартиру с готовым ремонтом. Здесь очень светлая кухня. Приезжайте на просмотр.'
    with tempfile.TemporaryDirectory() as tmp:
        os.chdir(tmp)
        f=Path(tmp)/'fixture';f.write_text('source');original=f.read_bytes()
        c=[clip(f,0,0,60),clip(f,1,60,150),clip(f,2,150,210)]
        w=make('сегодня мы покажем квартиру',.05)+make('сегодня мы покажем квартиру с готовым ремонтом',2.05)+make('а это мой личный комментарий',5.05)
        g=script_groups(c,w,script)
        assert len(g)==1 and len(g[0])==2 and g[0][1]['recommended']
        d=dict(total=210,rows=plan_rows(w,np.ones(210,bool),[0,60,150]),clips=c,groups=g,removed=0)
        wav('Voice.wav',np.zeros((210*N,2),'f'));select(d,[2])
        actual=load('plan.json');assert actual['total']==150 and actual['excluded']==60
        assert 'личный' in ' '.join(r['text'] for r in actual['rows'])
        assert f.read_bytes()==original and len(readwav('Selected.wav'))==150*N
        assert all(r['start']<r['end']<=actual['total'] for r in actual['rows'])
        assert not script_groups(c,w,'Чужой сценарий совсем не связан с этой записью.')
        assert not script_groups(c,w,script+' Сегодня мы покажем квартиру снова.')
        # A longer earlier take is not discarded in favour of a partial later one.
        w2=make('сегодня мы покажем квартиру с готовым ремонтом',.05)+make('сегодня мы покажем квартиру',3.05)
        c2=[clip(f,0,0,90),clip(f,1,90,150)]
        assert script_groups(c2,w2,script)[0][0]['recommended']
        # Single actual clip, no VAD edits: clear pause identifies retake.
        c3=[clip(f,0,0,210)]
        assert len(script_groups(c3,w,script))==1
        # Mismatched spoken material between two similar phrases prevents
        # auto-grouping them; an intentional repeat is ambiguous in the script.
        w3=make('сегодня мы покажем квартиру',.05)+make('совсем другой важный комментарий',2.05)+make('сегодня мы покажем квартиру с готовым ремонтом',5.05)
        assert not script_groups(c,w3,script)
        w4=make('здесь очень светлая кухня',.05)+make('приезжайте на просмотр',2.15)
        keep=np.ones(150,bool);keep[50:61]=False
        adjusted=preserve_sentence_pauses(keep.copy(),w4,script)
        assert adjusted.sum()>keep.sum() and np.all(adjusted[keep])
        print('PASS script: longer retake, reversed preference, same-clip restart, unrelated speech, repeated reference, pauses, frame/audio sync')
if __name__=='__main__':main()
