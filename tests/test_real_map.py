"""RealMap parser/validation tests plus optional real-public-OSM render and
actual ReelCut compositing. The XML fixture is clearly synthetic; real data
must be supplied as a local file. No network calls are made here.
"""
from pathlib import Path
import json,sys,tempfile,subprocess as sp
import xml.etree.ElementTree as ET

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"engine"))
from real_map import Dataset,composition,render,manual_point,polygon_anchor,FRAMES,COPYRIGHT


def fail(call):
    try:call()
    except ValueError:return
    raise AssertionError("Expected validation failure")


def fixture(path):
    root=ET.Element("osm",{"version":"0.6"})
    ET.SubElement(root,"bounds",dict(minlat="0.001",minlon="0.001",maxlat="0.009",maxlon="0.009"))
    next_id=1
    def n(a,b,tags=None):
        nonlocal next_id
        i=str(next_id);next_id+=1
        x=ET.SubElement(root,"node",dict(id=i,lat=str(a),lon=str(b)))
        for k,v in (tags or {}).items():ET.SubElement(x,"tag",dict(k=k,v=v))
        return i
    def way(refs,tags):
        nonlocal next_id
        i=str(next_id);next_id+=1
        el=ET.SubElement(root,"way",dict(id=i))
        for ref in refs:ET.SubElement(el,"nd",dict(ref=ref))
        for k,v in tags.items():ET.SubElement(el,"tag",dict(k=k,v=v))
        return i
    n(.005,.005,{"name":"Тест <script> ЖК"})
    n(.0057,.006,{"name":"Тестовая школа", "amenity":"school"})
    for z in (.0025,.0035,.0045,.0055,.0065,.0075):
        way([n(z,.001),n(z,.009)],{"highway":"residential","name":"Тестовая улица "+str(z)})
    poly=[n(.004,.004),n(.004,.0049),n(.0049,.0049),n(.0049,.004)]
    way(poly+[poly[0]],{"leisure":"park","name":"Тестовый сквер"})
    ET.ElementTree(root).write(path,encoding="utf-8",xml_declaration=True)


def parser_checks(folder):
    source=folder/"synthetic-map.osm";fixture(source)
    data=Dataset(source)
    assert data.declared and len(data.sha)==64
    report=data.inspect("Тест <script> ЖК","")
    c=report["candidates"][0]
    assert c["match"]=="exact" and c["lat"]==.005 and c["maxWidth"]>=800
    poi=next(p for p in report["pois"] if p["category"]=="Школа")
    html,count,_=composition(data,c,800,[poi["id"]],report["pois"])
    assert "© OpenStreetMap contributors" in html and "openstreetmap.org/copyright" in html
    assert "&lt;script&gt;" in html and '<script> ЖК' not in html
    assert "Тестовая школа" in html and "без маршрута" in html and count>=6
    assert data.inspect("Несуществующий ЖК")["candidates"]==[]
    assert data.inspect("Ручная точка","0.005, 0.005")["candidates"][0]["id"]=="manual"
    assert data.inspect("Ручная точка","https://www.openstreetmap.org/?mlat=0.005&mlon=0.005#map=16/0.005/0.005")["candidates"][0]["match"]=="manual"
    fail(lambda:data.inspect("Ручная точка","30, 30"))
    fail(lambda:manual_point("https://evil.example/#map=16/0.005/0.005"))
    fail(lambda:manual_point("NaN, 0.005"))
    fail(lambda:composition(data,c,9999,[],report["pois"]))
    fail(lambda:composition(data,c,800,["node/999"],report["pois"]))
    fail(lambda:composition(data,c,800,[poi["id"],poi["id"]],report["pois"]))
    fail(lambda:render(source,"0"*64,"Тест <script> ЖК","",c["id"],800,"[]",folder/"invalid.mov"))
    malicious=folder/"invalid.osm"
    malicious.write_text('<!DOCTYPE osm [<!ENTITY boom SYSTEM "file:///tmp/not-a-real-file">]><osm version="0.6">&boom;</osm>')
    fail(lambda:Dataset(malicious))
    malicious.write_text("<html>not osm</html>")
    fail(lambda:Dataset(malicious))
    malicious.write_text('<osm version="0.6"><remark>runtime error</remark></osm>')
    fail(lambda:Dataset(malicious))
    # A concave polygon's representative point must be on its actual footprint.
    p=polygon_anchor([(0,0),(0,3),(1,3),(1,1),(3,1),(3,0),(0,0)])
    assert p and (p[0]<1 or p[1]<1)
    print("RealMap parser, exact/no match/manual, selected POI, OSM attribution, XML injection and geometry checks PASS",flush=True)


def real_export(folder,source):
    from core import probe,run,sources,sec,save,wav,np,N,load,Image
    import io
    data=Dataset(source)
    query="Парк Краснодар"
    r=data.inspect(query)
    park=next(c for c in r["candidates"] if c["id"]=="relation/8166435" and c["match"]=="exact")
    garden=next(p for p in r["pois"] if p["title"]=="Японский сад")
    dest=folder/"public-park.mov"
    recipe=render(source,data.sha,query,"",park["id"],1200,json.dumps([garden["id"]]),dest)
    assert recipe["noRoute"] and recipe["copyright"]==COPYRIGHT
    assert recipe["center"]["match"]=="exact" and recipe["featureCount"]>=30
    stream=probe(dest)["streams"][0]
    assert int(stream["nb_frames"])==FRAMES and stream["pix_fmt"].startswith("yuva")
    raw=run("ffmpeg","-v","error","-ss","2","-i",dest,"-vf","alphaextract,scale=360:640,format=gray","-frames:v",1,"-f","rawvideo","-")
    a=np.frombuffer(raw,"u1").reshape(640,360)
    assert a[5,5]==0 and a.max()>200
    yy,xx=np.where(a>90)
    assert xx.min()>15 and xx.max()<318 and yy.min()>80 and yy.max()<500
    print("Real public OSM clip:",recipe["center"]["title"],recipe["center"]["lat"],recipe["center"]["lon"],"features",recipe["featureCount"],"alpha",xx.min(),xx.max(),yy.min(),yy.max(),flush=True)
    total=180
    base=folder/"synthetic.mp4"
    run("ffmpeg","-nostdin","-y","-v","error","-f","lavfi","-i","color=c=blue:s=360x640:r=30","-f","lavfi","-i","anullsrc=r=48000:cl=stereo","-frames:v",total,"-t",sec(total),"-c:v","libx264","-pix_fmt","yuv420p","-c:a","aac",base)
    clips,pr=sources([str(base)])
    assert clips[0]["n"]==total
    clips[0].update(at=0,original=0,offset=0)
    conf=dict(paths=[str(base)],pause=0,level=False,captionsOnly=True,reviewPauses=False)
    save(folder/"config.json",conf)
    save(folder/"plan.json",dict(project=pr,clips=clips,groups=[],total=total,removed=0,rows=[],config=conf))
    save(folder/"captions.json",[])
    wav(folder/"Voice.wav",np.zeros((total*N,2),"f"))
    voice=(folder/"Voice.wav").read_bytes()
    save(folder/"options.json",dict(behind=False,sound=False,strength=.85,enhance=False,dynamic=False,cinematic=False,captionStyle="ordinary"))
    item=dict(id="map-public",kind="video",path=str(dest),start=15,count=150,sourceStart=0,sourceCount=150,x=.5,y=.5,scale=1,opacity=1,volume=0)
    doc=dict(version=1,timescale=30,items=[item])
    save(folder/"media-tracks.json",doc)
    p=sp.run([sys.executable,"-B",str(ROOT/"engine/main.py"),"export"],cwd=folder,capture_output=True)
    assert p.returncode==0,(p.stdout.decode(),p.stderr.decode())
    v=folder/"Export/Reel.mp4"
    stream=probe(v)["streams"][0]
    assert (stream["width"],stream["height"])==(1080,1920) and int(stream["nb_frames"])==total
    assert (folder/"Voice.wav").read_bytes()==voice and load(folder/"media-tracks.json")==doc
    png=run("ffmpeg","-v","error","-ss","2.5","-i",v,"-vf","scale=540:960","-frames:v",1,"-f","image2pipe","-c:v","png","-")
    im=Image.open(io.BytesIO(png)).convert("RGB")
    assert im.getpixel((5,5))[2]>180
    im.save(folder/"composite.png")
    print("Actual ReelCut export 1080x1920 / 180 frames, original voice and tracks unchanged PASS",flush=True)


if __name__=="__main__":
    if len(sys.argv)==3:
        folder=Path(sys.argv[1]);folder.mkdir(parents=True,exist_ok=False)
        parser_checks(folder)
        real_export(folder,Path(sys.argv[2]))
    else:
        with tempfile.TemporaryDirectory(prefix="reelcut-realmap-parser-") as d:
            parser_checks(Path(d))
