"""Render a small, user-imported OpenStreetMap XML extract locally.
No geocoding API, tile scraping, map requests, routing or external assets.
OSM data © OpenStreetMap contributors, ODbL:
https://www.openstreetmap.org/copyright
"""
from __future__ import annotations

import hashlib
import html
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

W, H = 740, 590
FRAMES = 150
MAX_FILE = 18 * 1024 * 1024
SCALES = (400, 800, 1200)
ATTRIBUTION = "© OpenStreetMap contributors"
COPYRIGHT = "https://www.openstreetmap.org/copyright"
LICENCE = "https://opendatacommons.org/licenses/odbl/1-0/"
R = 6378137.0
KEYS = {
    "name", "name:ru", "official_name", "alt_name", "short_name",
    "addr:street", "addr:housenumber", "addr:city", "highway",
    "building", "leisure", "natural", "landuse", "water", "waterway",
    "amenity", "shop", "public_transport", "railway", "type",
}
ROAD = {
    "motorway": 13, "trunk": 12, "primary": 11, "secondary": 9,
    "tertiary": 7, "residential": 4.5, "unclassified": 4,
    "living_street": 4, "service": 3.0, "pedestrian": 2.6,
    "cycleway": 2, "footway": 1.4, "path": 1.3, "steps": 1.3,
    "track": 1.6, "motorway_link": 7, "trunk_link": 6,
    "primary_link": 6, "secondary_link": 5, "tertiary_link": 4,
}


def clean_text(value, limit=100):
    if not isinstance(value, str):
        return ""
    value = " ".join(value.split())
    return "".join(ch for ch in value if ord(ch) >= 32 and ord(ch) != 127)[:limit].strip()


def label(value, limit=70):
    result = clean_text(value, limit + 1)
    if not result or len(result) > limit:
        raise ValueError("Введите название общественного места (до 70 символов).")
    return result


def norm(value):
    value = clean_text(value, 240).casefold().replace("ё", "е")
    value = re.sub(r"\b(жк|жилой комплекс)\b", "", value)
    return " ".join(re.findall(r"[\w]+", value, re.UNICODE))


def point(lat, lon):
    try:
        lat, lon = float(lat), float(lon)
    except (TypeError, ValueError, OverflowError):
        raise ValueError("Некорректные координаты.") from None
    if not (math.isfinite(lat) and math.isfinite(lon) and -85 < lat < 85 and -179.99 < lon < 179.99):
        raise ValueError("Координаты находятся за пределами поддерживаемой карты.")
    return lat, lon


def manual_point(value):
    value = value.strip()
    if not value:
        return None
    if len(value) > 600:
        raise ValueError("Слишком длинная ссылка на карту.")
    if "://" in value:
        u = urlsplit(value)
        if u.scheme != "https" or u.hostname not in ("www.openstreetmap.org", "openstreetmap.org") or u.username or u.password or u.port not in (None, 443):
            raise ValueError("Нужна ссылка именно с openstreetmap.org, не сторонняя карта.")
        args = parse_qs(u.query)
        if len(args.get("mlat", [])) == len(args.get("mlon", [])) == 1:
            return (*point(args["mlat"][0], args["mlon"][0]), "Метка из ссылки OSM")
        m = re.search(r"(?:^|&)map=\d{1,2}/(-?\d+(?:\.\d+)?)/(-?\d+(?:\.\d+)?)(?:&|$)",u.fragment)
        if m:
            return (*point(*m.groups()), "Центр карты из ссылки OSM")
        raise ValueError("Скопируйте ссылку с координатами из «Поделиться» или центра карты.")
    m = re.fullmatch(r"(-?\d+(?:\.\d+)?)\s*(?:,|;|\s+)\s*(-?\d+(?:\.\d+)?)", value)
    if not m:
        raise ValueError("Введите широту и долготу через запятую, например 45.04, 39.03.")
    return (*point(*m.groups()), "Координаты вручную")


def read_tags(el):
    return {t.attrib["k"]:clean_text(t.attrib.get("v",""), 160) for t in el.findall("tag") if t.attrib.get("k") in KEYS}


def name_for(tags):
    return tags.get("name:ru") or tags.get("name") or tags.get("official_name") or clean_text(" ".join(tags.get(k, "") for k in ("addr:street", "addr:housenumber")), 100)


def style_for(tags):
    if tags.get("natural") == "water" or tags.get("water") or tags.get("landuse") in ("reservoir", "basin"):
        return "water"
    if tags.get("leisure") in ("park", "garden", "nature_reserve") or tags.get("landuse") in ("forest", "grass", "recreation_ground", "village_green", "meadow") or tags.get("natural") in ("wood", "scrub", "grassland"):
        return "green"
    if tags.get("building") and tags.get("building") not in ("no", "construction"):
        return "building"
    return None


def poi_category(tags):
    a, l = tags.get("amenity"), tags.get("leisure")
    if a == "school":
        return "Школа"
    if a == "kindergarten":
        return "Детский сад"
    if a in ("hospital", "clinic"):
        return "Медучреждение"
    if l == "park":
        return "Парк"
    if tags.get("shop") == "supermarket":
        return "Супермаркет"
    if tags.get("highway") == "bus_stop" or tags.get("public_transport") in ("platform", "station") or tags.get("railway") in ("station", "tram_stop", "halt"):
        return "Остановка / станция"
    return ""


def extent(coords):
    lats, lons = zip(*coords)
    return min(lats), min(lons), max(lats), max(lons)


def inside(bounds, lat, lon):
    s,w,n,e=bounds
    return s<=lat<=n and w<=lon<=e


def map_center(coords):
    s,w,n,e=extent(coords)
    return (s+n)/2, (w+e)/2


def polygon_anchor(outer, holes=()):
    """Representative point inside a complete OSM footprint, not an entrance."""
    s,w,n,e=extent(outer)
    def crossings(ring,y):
        vals=[]
        for (a,b),(c,d) in zip(ring,ring[1:]):
            if (a>y)!=(c>y):
                vals.append(b+(d-b)*(y-a)/(c-a))
        return vals
    def contained(ring,lat,lon):
        return sum(x>lon for x in crossings(ring,lat))%2==1
    # Shoelace centroid after translation to avoid cancellation for very
    # small polygons with many decimal coordinate digits.
    points=[(lon-w,lat-s) for lat,lon in outer]
    twice_area=0.0;cx=cy=0.0
    for (ax,ay),(bx,by) in zip(points,points[1:]):
        cross=ax*by-bx*ay;twice_area+=cross
        cx+=(ax+bx)*cross;cy+=(ay+by)*cross
    if abs(twice_area)>1e-17:
        p=(s+cy/(3*twice_area),w+cx/(3*twice_area))
        if contained(outer,*p) and not any(contained(h,*p) for h in holes):
            return p
    # Concave shape or a hole: take the midpoint of the largest interval
    # known to lie in the outer polygon and not in any inner polygon.
    best=None
    for fraction in (.5,.375,.625,.25,.75,.125,.875):
        y=s+(n-s)*fraction
        edges=sorted(crossings(outer,y)+[x for h in holes for x in crossings(h,y)])
        for a,b in zip(edges,edges[1:]):
            x=(a+b)/2
            if b>a and contained(outer,y,x) and not any(contained(h,y,x) for h in holes):
                if best is None or b-a>best[0]:best=(b-a,y,x)
    return (best[1],best[2]) if best else None


def projected(lat, lon, origin):
    """Local Web Mercator relative to a point, ground-scaled at its latitude."""
    lat0,lon0=origin
    factor=R*math.cos(math.radians(lat0))
    merc=lambda a: math.asinh(math.tan(math.radians(a)))
    return factor*math.radians(lon-lon0), factor*(merc(lat0)-merc(lat))


class Dataset:
    def __init__(self, source):
        source=Path(source)
        if source.suffix.lower() not in (".osm", ".xml") or not source.is_file():
            raise ValueError("Выберите файл .osm или .xml, экспортированный из OpenStreetMap.")
        with source.open("rb") as f:
            raw=f.read(MAX_FILE+1)
        if not raw or len(raw)>MAX_FILE:
            raise ValueError("Нужен небольшой участок OSM XML, не более 18 МБ.")
        # OSM XML uses UTF-8. Fail closed on DTD/entities and alternate
        # encodings, rather than accepting external or expanded content.
        if b"\x00" in raw or re.search(br"<!\s*(?:DOCTYPE|ENTITY)",raw,re.I):
            raise ValueError("Неподдерживаемый или небезопасный XML.")
        self.sha=hashlib.sha256(raw).hexdigest()
        try:
            tree=ET.fromstring(raw)
        except ET.ParseError:
            raise ValueError("Файл не является корректным OSM XML.") from None
        if tree.tag!="osm" or tree.get("version")!="0.6" or len(tree)>110000 or tree.find("remark") is not None:
            raise ValueError("Нужен небольшой экспорт OpenStreetMap XML версии 0.6.")
        self.nodes={}
        self.ways={}
        self.relations={}
        self.node_tags={}
        self.declared=False
        for el in tree:
            t=el.tag
            if t not in ("node","way","relation"):
                continue
            i=el.get("id","")
            if not re.fullmatch(r"[1-9]\d{0,17}",i):
                raise ValueError("Некорректный ID объекта OSM.")
            if t=="node":
                coords=point(el.get("lat"),el.get("lon"))
                if i in self.nodes and self.nodes[i]!=coords:
                    raise ValueError("В файле конфликтующие координаты объекта.")
                self.nodes[i]=coords
                tags=read_tags(el)
                if tags:
                    self.node_tags.setdefault(i,{}).update(tags)
            elif t=="way":
                refs=tuple(nd.get("ref","") for nd in el.findall("nd"))
                if len(refs)>15000:
                    raise ValueError("Слишком сложная геометрия OSM.")
                old=self.ways.get(i)
                tags=read_tags(el)
                if old and old[0]!=refs:
                    raise ValueError("В файле конфликтующая геометрия.")
                self.ways[i]=(refs, dict(old[1] if old else {}, **tags))
            else:
                members=tuple((m.get("type"),m.get("ref"),m.get("role","")) for m in el.findall("member"))
                if len(members)>4000:
                    raise ValueError("Слишком сложная составная геометрия OSM.")
                old=self.relations.get(i)
                if old and old[0]!=members:
                    raise ValueError("В файле конфликтующие связи.")
                self.relations[i]=(members,dict(old[1] if old else {},**read_tags(el)))
        if not self.nodes or len(self.nodes)>85000 or len(self.ways)>11000 or len(self.relations)>2500:
            raise ValueError("Пустой или слишком большой участок карты.")
        b=tree.find("bounds")
        if b is not None:
            s,w=point(b.get("minlat"),b.get("minlon"))
            n,e=point(b.get("maxlat"),b.get("maxlon"))
            self.bounds=(s,w,n,e)
            self.declared=True
        else:
            self.bounds=extent(self.nodes.values())
        s,w,n,e=self.bounds
        center=((s+n)/2,(w+e)/2)
        x,y=projected(n,e,center)
        if not (s<n and w<e and n-s<.12 and e-w<.16 and x*2<=9000 and abs(y)*2<=9000):
            raise ValueError("Выберите небольшой район до 9 км по ширине и высоте.")
        meta=tree.find("meta")
        self.date=clean_text(meta.get("osm_base",""),40) if meta is not None else ""

    def way_coords(self, refs):
        if len(refs)<2 or any(i not in self.nodes for i in refs):
            return None
        return [self.nodes[i] for i in refs]

    def relation_rings(self, members):
        """Return complete outer / inner rings only; never fill guessed gaps."""
        rings=[]
        for role in ("outer","inner"):
            chains=[]
            for t,i,r in members:
                if t!="way" or (r or "outer")!=role:
                    continue
                v=self.ways.get(i)
                if not v or not self.way_coords(v[0]):
                    continue
                chains.append(list(v[0]))
            while chains:
                chain=chains.pop()
                while chain[0]!=chain[-1]:
                    match=None
                    for ix,other in enumerate(chains):
                        if chain[-1]==other[0]:
                            match=(ix,other[1:]);break
                        if chain[-1]==other[-1]:
                            match=(ix,list(reversed(other[:-1])));break
                    if match is None:
                        # Try the opposite endpoint before giving up.
                        chain.reverse()
                        for ix,other in enumerate(chains):
                            if chain[-1]==other[0]:
                                match=(ix,other[1:]);break
                            if chain[-1]==other[-1]:
                                match=(ix,list(reversed(other[:-1])));break
                    if match is None:
                        break
                    ix,more=match
                    chains.pop(ix)
                    chain+=more
                if len(chain)>=4 and chain[0]==chain[-1]:
                    rings.append((role,[self.nodes[id_] for id_ in chain]))
        return rings

    def features(self):
        for i,tags in self.node_tags.items():
            yield "node/"+i,tags,self.nodes[i],"Точка OSM"
        for i,(refs,tags) in self.ways.items():
            if not name_for(tags):
                continue
            coords=self.way_coords(refs)
            if coords:
                if refs[0]==refs[-1] and len(refs)>=4:
                    p=polygon_anchor(coords)
                    if p:yield "way/"+i,tags,p,"Точка внутри контура OSM"
                else:
                    # Choose an actual node of a linear feature, not a
                    # bounding-box center that could lie away from the road.
                    yield "way/"+i,tags,coords[len(coords)//2],"Точка объекта OSM"
        for i,(members,tags) in self.relations.items():
            if not name_for(tags):
                continue
            rings=self.relation_rings(members)
            outers=[ring for role,ring in rings if role=="outer"]
            holes=[ring for role,ring in rings if role=="inner"]
            if outers:
                def area(ring):
                    s,w,n,e=extent(ring)
                    return abs(sum((a[1]-w)*(b[0]-s)-(b[1]-w)*(a[0]-s) for a,b in zip(ring,ring[1:])))
                outer=max(outers,key=area)
                p=polygon_anchor(outer,holes)
                if p:yield "relation/"+i,tags,p,"Точка внутри видимого контура OSM"

    def within_width(self, coords):
        s,w,n,e=self.bounds
        lat,lon=coords
        if not inside(self.bounds,lat,lon):
            return 0
        dxw,_=projected(lat,w,coords)
        dxe,_=projected(lat,e,coords)
        _,dys=projected(s,lon,coords)
        _,dyn=projected(n,lon,coords)
        return max(0,math.floor(min(abs(dxw)*2,abs(dxe)*2,abs(dys)*2*W/H,abs(dyn)*2*W/H)))

    def inspect(self, query, manual=""):
        q=label(query)
        normalized=norm(q)
        if len(normalized)<2:
            raise ValueError("Введите более точное название или адрес.")
        candidates=[]; pois=[]
        for id_,tags,coords,kind in self.features():
            lat,lon=coords
            if not inside(self.bounds,lat,lon):
                continue
            title=clean_text(name_for(tags),80)
            if not title:
                continue
            address=clean_text(" ".join(tags.get(k,"") for k in ("addr:street","addr:housenumber","addr:city")),120)
            parts=[title,tags.get("alt_name",""),tags.get("official_name",""),tags.get("short_name",""),address]
            names=[norm(v) for v in parts if v]
            exact=normalized in names
            partial=len(normalized)>=3 and any(set(normalized.split())<=set(n.split()) for n in names)
            detail=kind+(" · "+address if address else "")
            obj=dict(id=id_,title=title,detail=detail,lat=lat,lon=lon,maxWidth=self.within_width(coords),kind=kind)
            if exact or partial:
                obj["match"]="exact" if exact else "partial"
                candidates.append(obj)
            cat=poi_category(tags)
            if cat:
                pois.append(dict(id=id_,title=title,category=cat,lat=lat,lon=lon))
        candidates.sort(key=lambda o:(o["match"]!="exact",-o["maxWidth"],o["title"],o["id"]))
        candidates=candidates[:12]
        p=manual_point(manual)
        if p:
            lat,lon,kind=p
            if not inside(self.bounds,lat,lon):
                raise ValueError("Указанная точка вне импортированного участка. Экспортируйте карту вокруг неё.")
            candidates.insert(0,dict(id="manual",title=q,detail=kind+" · требует сверки на карте",lat=lat,lon=lon,maxWidth=self.within_width((lat,lon)),kind=kind,match="manual"))
        if candidates:
            def distance(poi):
                return min(math.hypot(*projected(poi["lat"],poi["lon"],(c["lat"],c["lon"]))) for c in candidates)
            pois.sort(key=distance)
            result=[]
            for poi in pois:
                if distance(poi)>1200:
                    continue
                if any(norm(x["title"])==norm(poi["title"]) and math.hypot(*projected(poi["lat"],poi["lon"],(x["lat"],x["lon"])))<45 for x in result):
                    continue
                result.append(poi)
                if len(result)>=90:
                    break
            pois=result
        else:
            pois=[]
        return dict(version=1,sha=self.sha,bounds=list(self.bounds),declared=self.declared,date=self.date,candidates=candidates,pois=pois,nodeCount=len(self.nodes),wayCount=len(self.ways),attribution=ATTRIBUTION,copyright=COPYRIGHT)


def intersects(coords, origin, width):
    lat0,lon0=origin
    s,w,n,e=extent(coords)
    left,top=projected(n,w,origin)
    right,bottom=projected(s,e,origin)
    return left<=width/2 and right>=-width/2 and top<=width*H/W/2 and bottom>=-width*H/W/2


def xy(coords, origin, width):
    x,y=projected(*coords,origin)
    return W/2+x*W/width,H/2+y*W/width


def path_svg(coords, origin, width, closed=False):
    pts=[xy(p,origin,width) for p in coords]
    out=[pts[0]]
    for p in pts[1:-1]:
        if math.hypot(p[0]-out[-1][0],p[1]-out[-1][1])>.6:
            out.append(p)
    out.append(pts[-1])
    return "M"+"L".join(f"{x:.1f},{y:.1f}" for x,y in out)+("Z" if closed else "")


def vector_map(data, origin, width, pois):
    areas={"water":[],"green":[],"building":[]}
    paints={"water":("#365c72","#4e8097"),"green":("#3c5546","#4e6957"),"building":("#566067","#68737a")}
    roads=[]
    waterways=[]
    for refs,tags in data.ways.values():
        coords=data.way_coords(refs)
        if not coords or not intersects(coords,origin,width):
            continue
        area=style_for(tags)
        if area and len(refs)>=4 and refs[0]==refs[-1]:
            areas[area].append(path_svg(coords,origin,width,True))
        road=ROAD.get(tags.get("highway"))
        if road:
            roads.append((road,path_svg(coords,origin,width),coords,tags.get("name:ru") or tags.get("name") or ""))
        elif tags.get("waterway") in ("river","stream","canal"):
            waterways.append(path_svg(coords,origin,width))
    for members,tags in data.relations.values():
        area=style_for(tags)
        if area and tags.get("type")=="multipolygon":
            rings=data.relation_rings(members)
            if not any(role=="outer" and intersects(coords,origin,width) for role,coords in rings):
                continue
            areas[area].append(" ".join(path_svg(coords,origin,width,True) for role,coords in rings))
    count=sum(len(v) for v in areas.values())+len(roads)+len(waterways)
    if count<5 or len(roads)<2:
        raise ValueError("В выбранном участке недостаточно дорожной геометрии. Увеличьте или повторно экспортируйте участок.")
    if count>6500:
        raise ValueError("Этот участок слишком сложный. Выберите меньший охват.")
    layers=[]
    for typ in ("green","water","building"):
        fill,stroke=paints[typ]
        for d in areas[typ]:
            if d:
                layers.append(f'<path d="{d}" fill="{fill}" stroke="{stroke}" stroke-width="0.8" fill-rule="evenodd"/>')
    for d in waterways:
        layers.append(f'<path d="{d}" fill="none" stroke="#5892ad" stroke-width="3" stroke-linecap="round"/>')
    for rw,d,_,_ in sorted(roads,key=lambda r:r[0]):
        layers.append(f'<path d="{d}" fill="none" stroke="#283137" stroke-width="{rw+2.6}" stroke-linecap="round" stroke-linejoin="round"/>')
    for rw,d,_,_ in sorted(roads,key=lambda r:r[0]):
        stroke="#b2a78e" if rw>=7 else "#8e9292" if rw>=4 else "#777f7d"
        layers.append(f'<path d="{d}" fill="none" stroke="{stroke}" stroke-width="{rw}" stroke-linecap="round" stroke-linejoin="round"/>')
    # Only real road names with a reasonably long visible segment; omit
    # crowded labels rather than placing any label on a guessed street.
    label_boxes=[]
    shown=set()
    for rw,d,coords,name in sorted(roads,key=lambda r:-r[0]):
        name=clean_text(name,31)
        if rw<4 or not name or name in shown or len(label_boxes)>=6:
            continue
        pts=[xy(p,origin,width) for p in coords]
        runs=[]
        for (a,b) in zip(pts,pts[1:]):
            cx,cy=(a[0]+b[0])/2,(a[1]+b[1])/2
            length=math.hypot(b[0]-a[0],b[1]-a[1])
            if 60<cx<W-60 and 45<cy<H-45 and length>42 and math.hypot(cx-W/2,cy-H/2)>85:
                runs.append((length,cx,cy,a,b))
        if not runs:
            continue
        _,cx,cy,a,b=max(runs)
        box=(cx-4.9*len(name)-8,cy-13,cx+4.9*len(name)+8,cy+13)
        if box[0]<18 or box[2]>W-18 or any(not (box[2]<bb[0] or box[0]>bb[2] or box[3]<bb[1] or box[1]>bb[3]) for bb in label_boxes):
            continue
        if any(math.hypot(cx-xy((p["lat"],p["lon"]),origin,width)[0],cy-xy((p["lat"],p["lon"]),origin,width)[1])<48 for p in pois):
            continue
        label_boxes.append(box)
        shown.add(name)
        angle=math.degrees(math.atan2(b[1]-a[1],b[0]-a[0]))
        if angle>90:angle-=180
        if angle<-90:angle+=180
        layers.append(f'<text x="{cx:.1f}" y="{cy:.1f}" transform="rotate({angle:.1f} {cx:.1f} {cy:.1f})" text-anchor="middle" font-size="17" fill="#faf6ec" stroke="#30373a" stroke-width="3.2" paint-order="stroke">{html.escape(name)}</text>')
    maxzoom=1.16
    prior=[]
    for index,p in enumerate(pois,1):
        px,py=xy((p["lat"],p["lon"]),origin,width)
        if not (29<px<W-29 and 29<py<H-29):
            raise ValueError("Выбранный объект находится за пределами выбранного охвата.")
        if math.hypot(px-W/2,py-H/2)<43 or any(math.hypot(px-q[0],py-q[1])<31 for q in prior):
            raise ValueError("Метки слишком близко друг к другу. Выберите меньше объектов или меньший охват.")
        prior.append((px,py))
        if abs(px-W/2)>1:maxzoom=min(maxzoom,(W/2-24)/abs(px-W/2))
        if abs(py-H/2)>1:maxzoom=min(maxzoom,(H/2-24)/abs(py-H/2))
        layers.append(f'<g class="poi-mark" transform="translate({px:.1f},{py:.1f})"><circle r="16" fill="#f2f4ef" stroke="#223036" stroke-width="3"/><text y="5.5" text-anchor="middle" font-size="17" font-weight="800" fill="#202b31">{index}</text></g>')
    combined="".join(layers)
    if len(combined)>4*1024*1024:
        raise ValueError("Слишком сложная геометрия для анимации.")
    return combined, max(1,min(maxzoom,1.16)),count


CSS="""html,body{margin:0;background:transparent;font-family:Arial,Helvetica,sans-serif;color:#f7f6f1}
#root{position:relative;width:1080px;height:1920px;overflow:hidden}
.card{position:absolute;box-sizing:border-box;left:90px;top:300px;width:800px;padding:28px;background:#192326f9;border:2px solid #ffffff29;border-radius:28px;box-shadow:0 10px 40px #07101750}
.eyebrow{font-size:27px;letter-spacing:3px;font-weight:700;color:#f4c15e}
.title{font-size:46px;font-weight:750;line-height:1.11;margin:12px 0 20px;overflow-wrap:anywhere}
.view{width:740px;height:590px;border-radius:17px;background:#303d44;overflow:hidden;position:relative}
.view svg{display:block;width:740px;height:590px}
.compass{position:absolute;right:12px;top:12px;background:#25333be8;padding:8px 12px;border-radius:10px;color:#fff;font-size:20px;text-align:center;line-height:1.18}
.legend{margin:16px 0 10px;display:flex;flex-direction:column;gap:8px;font-size:25px}
.legend-row{display:flex;gap:12px;align-items:center;line-height:1.12}
.legend-row b{font-size:20px;min-width:30px;text-align:center;border-radius:12px;padding:5px 1px;color:#202b31;background:#f2f4ef}
.legend-row span{overflow-wrap:anywhere}
.footer{border-top:1px solid #ffffff22;padding-top:12px;margin-top:10px;font-size:24px;line-height:1.25;color:#dedfda}
.footer strong{color:#fff}
"""


def composition(data, chosen, width, poi_ids, supplied_pois):
    origin=(chosen["lat"],chosen["lon"])
    if width not in SCALES or width>chosen["maxWidth"]:
        raise ValueError("Охват не помещается в скачанный участок. Уменьшите его или экспортируйте карту заново.")
    if len(poi_ids)>3 or len(set(poi_ids))!=len(poi_ids):
        raise ValueError("Выберите не более трёх объектов.")
    by_id={p["id"]:p for p in supplied_pois}
    if any(i not in by_id or i==chosen["id"] for i in poi_ids):
        raise ValueError("Объект не найден в исходном файле либо уже является основной точкой.")
    pois=[by_id[i] for i in poi_ids]
    vectors,zoom,count=vector_map(data,origin,width,pois)
    title=html.escape(clean_text(chosen["title"],70))
    def legend_text(p):
        title=clean_text(p["title"],54)
        return title if norm(title).startswith(norm(p["category"])) else p["category"]+" · "+title
    legends="".join(f'<div class="legend-row"><b>{i}</b><span>{html.escape(legend_text(p))}</span></div>' for i,p in enumerate(pois,1))
    if not legends:
        legends='<div class="legend-row"><span>Местоположение объекта · без маршрута</span></div>'
    else:
        legends+='<div style="font-size:21px;color:#c9ccca">Объекты по данным карты · без маршрута</div>'
    body=f'''<div class="card">
    <div class="eyebrow">ЛОКАЦИЯ · СЕВЕР СВЕРХУ</div><div class="title">{title}</div>
    <div class="view"><svg width="{W}" height="{H}" viewBox="0 0 {W} {H}" aria-label="Реальная геометрия OpenStreetMap"><g id="camera">{vectors}</g>
    <circle class="pulse" cx="{W/2}" cy="{H/2}" r="32" fill="none" stroke="#ffd36c" stroke-width="5" opacity=".7"/>
    <g id="destination"><circle cx="{W/2}" cy="{H/2}" r="20" fill="#fbc85d" stroke="#101c20" stroke-width="5"/><circle cx="{W/2}" cy="{H/2}" r="6.8" fill="#142127"/></g>
    </svg><div class="compass">▲<br>С</div></div>
    <div class="legend">{legends}</div>
    <div class="footer"><strong>{ATTRIBUTION}</strong> · ODbL<br>openstreetmap.org/copyright</div></div>'''
    js=f'''const tl=gsap.timeline({{paused:true}});tl.from(".card",{{opacity:0,y:32,duration:.35,ease:"power2.out"}},0);
    tl.to("#camera",{{scale:{zoom:.4f},svgOrigin:"{W/2} {H/2}",duration:1.15,ease:"power2.out"}},.3);
    tl.from("#destination",{{scale:.65,svgOrigin:"{W/2} {H/2}",opacity:0,duration:.38,ease:"back.out(1.4)"}},.60);
    tl.fromTo(".pulse",{{scale:.7,opacity:.85,svgOrigin:"{W/2} {H/2}"}},{{scale:1.55,opacity:0,duration:1.0,ease:"power2.out"}},.75);
    tl.from(".legend-row",{{opacity:0,y:9,duration:.35,stagger:.12,ease:"power2.out"}},1.0);
    tl.to(".card",{{opacity:0,y:-16,duration:.3}},4.7);window.__timelines={{root:tl}};'''
    result='<!doctype html><html lang="ru"><head><meta charset="utf-8"><style>'+CSS+'</style></head><body><div id="root" data-composition-id="root" data-width="1080" data-height="1920" data-duration="5" data-fps="30">'+body+'</div><script src="gsap.min.js"></script><script>'+js+'</script></body></html>'
    return result,count,pois


def render(source, sha, query, manual, candidate_id, scale, poi_json, dest):
    data=Dataset(source)
    if data.sha!=sha:
        raise ValueError("Файл OSM поменялся после проверки. Найдите объект повторно.")
    inspected=data.inspect(query,manual)
    chosen=next((c for c in inspected["candidates"] if c["id"]==candidate_id),None)
    if not chosen:
        raise ValueError("Выбранная точка не найдена. Проверьте её заново.")
    try:
        width=int(scale)
        ids=json.loads(poi_json)
        if not isinstance(ids,list) or not all(isinstance(x,str) and len(x)<45 for x in ids):
            raise ValueError()
    except (ValueError,TypeError):
        raise ValueError("Некорректный охват или дополнительные объекты.") from None
    content,count,pois=composition(data,chosen,width,ids,inspected["pois"])
    dest=Path(dest)
    side=dest.with_suffix(".json")
    if not dest.is_absolute() or dest.suffix!=".mov" or dest.exists() or side.exists():
        raise ValueError("Некорректный путь экспорта.")
    dest.parent.mkdir(parents=True,exist_ok=True)
    if shutil.disk_usage(dest.parent).free<1024**3:
        raise ValueError("Для рендера нужен минимум 1 ГБ свободного места.")
    runtime=Path.home()/"Library/Application Support/ReelCut Studio/HyperFrames-0.10.86"
    cli=runtime/"node_modules/.bin/hyperframes"
    vendor=runtime/"node_modules/hyperframes/dist/vendor/npm/gsap@3.15.0/dist/gsap.min.js"
    browser=Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    if not cli.is_file() or not vendor.is_file() or not browser.is_file():
        raise ValueError("Не найден локальный HyperFrames или Google Chrome.")
    with tempfile.TemporaryDirectory(prefix=".real-map-",dir=dest.parent) as folder:
        work=Path(folder)
        (work/"index.html").write_text(content,encoding="utf-8")
        shutil.copyfile(vendor,work/"gsap.min.js")
        env={"PATH":"/opt/homebrew/bin:/usr/bin:/bin","HOME":str(work),"LANG":"en_US.UTF-8","DO_NOT_TRACK":"1","HYPERFRAMES_NO_TELEMETRY":"1","HYPERFRAMES_NO_UPDATE_CHECK":"1","HYPERFRAMES_NO_AUTO_INSTALL":"1","HYPERFRAMES_NO_OPTIONAL_INSTALL":"1","HYPERFRAMES_NO_ORPHAN_CLEANUP":"1","HYPERFRAMES_NO_CAPTURE_DOTENV":"1","HYPERFRAMES_BROWSER_PATH":str(browser),"HYPERFRAMES_CONFIG_DIR":str(work/"config"),"HYPERFRAMES_CACHE_DIR":str(work/"cache")}
        result=work/"render.mov"
        p=subprocess.Popen([str(cli),"render",str(work),"--format","mov","--fps","30","--workers","1","--low-memory-mode","--frames-cache-dir","off","--output",str(result)],cwd=work,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            logs,_=p.communicate(timeout=135)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid,signal.SIGKILL);p.communicate()
            raise ValueError("Превышено время ожидания HyperFrames.") from None
        if p.returncode:
            raise ValueError("HyperFrames: "+logs.decode(errors="replace")[-900:])
        ss=json.loads(subprocess.check_output(["/opt/homebrew/bin/ffprobe","-v","error","-show_streams","-of","json",str(result)],timeout=15))["streams"]
        v=next((s for s in ss if s.get("codec_type")=="video"),{})
        if not(v.get("codec_name")=="prores" and str(v.get("pix_fmt","")).startswith("yuva") and (v.get("width"),v.get("height"))==(1080,1920) and int(v.get("nb_frames",0))==FRAMES and not any(s.get("codec_type")=="audio" for s in ss)):
            raise ValueError("Некорректный прозрачный видеослой.")
        recipe=dict(version=1,kind="real_map",source="user-imported OSM XML",sourceSha256=sha,sourceDate=data.date,attribution=ATTRIBUTION,copyright=COPYRIGHT,licence=LICENCE,descriptionCredit=ATTRIBUTION+" · "+COPYRIGHT,center=chosen,widthMetres=width,pois=pois,featureCount=count,noRoute=True)
        tmp_recipe=work/"recipe.json"
        tmp_recipe.write_text(json.dumps(recipe,ensure_ascii=False,indent=2),encoding="utf-8")
        result.replace(dest)
        try:
            tmp_recipe.replace(side)
        except OSError:
            dest.unlink(missing_ok=True)
            raise
    return recipe


def main(argv):
    if len(argv)==4 and argv[0]=="inspect":
        print(json.dumps(Dataset(argv[1]).inspect(argv[2],argv[3]),ensure_ascii=False))
    elif len(argv)==9 and argv[0]=="render":
        render(*argv[1:])
    else:
        raise ValueError("Некорректный вызов RealMap.")


if __name__=="__main__":
    try:
        main(sys.argv[1:])
    except (ValueError, OSError, subprocess.SubprocessError) as e:
        print(str(e),file=sys.stderr)
        sys.exit(1)
