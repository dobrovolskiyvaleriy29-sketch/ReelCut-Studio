"""Offline graphics engine checks; synthetic source only."""
import sys, tempfile, unittest
from pathlib import Path
from PIL import Image, ImageDraw
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'engine'))
import cinematic as c

class CinematicTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.path=Path(self.tmp.name)/'fixture.png'
        im=Image.new('RGB',(800,450),(15,65,103))
        d=ImageDraw.Draw(im)
        d.rectangle((40,30,760,420),outline=(216,237,255),width=10)
        d.rectangle((320,130,470,330),fill=(234,102,87))
        im.save(self.path)
        self.base=Image.new('RGB',c.SIZE,(36,69,94))
    def tearDown(self): self.tmp.cleanup()
    def event(self,kind,**kwargs):
        return dict(id=kind,kind=kind,start=10,end=70,text='45 м² | Площадь',behind=False,images=[str(self.path)],**kwargs)
    def prepare(self,rows,window=0,total=100):
        return c.prepare({'cinematic':True,'cinema':rows},total,window)
    def test_all_graphics(self):
        for kind in sorted(c.KINDS-{'ai'}):
            with self.subTest(kind=kind):
                ev=self.event(kind)
                if kind=='cards':ev['images']*=3
                fx=self.prepare([ev]);n=14 if kind in {'flash','whip'} else 35
                im=c.compose(self.base,n,fx)
                self.assertEqual((im.mode,im.size),('RGBA',c.SIZE))
                self.assertIsNotNone(im.getbbox())
                self.assertIsNone(c.compose(self.base,9,fx).getbbox())
                self.assertIsNone(c.compose(self.base,70,fx).getbbox())
    def test_disabled_and_ai(self):
        self.assertEqual(c.prepare({'cinema':[{'kind':'bad'}]},100),[])
        row=self.event('ai')
        self.assertEqual(self.prepare([row]),[])
        row['text']='x'*500
        row['images']=['/nonexistent/ai_reference.jpg']*10
        self.assertEqual(self.prepare([row]),[])
    def test_absolute_time_window(self):
        e=self.event('phone')
        full=self.prepare([e]);cut=self.prepare([e],window=30,total=22)
        self.assertEqual((cut[0]['a'],cut[0]['b'],cut[0]['origin'],cut[0]['stop']),(0,22,-20,40))
        self.assertEqual(c.compose(self.base,45,full).tobytes(),c.compose(self.base,15,cut).tobytes())
        self.assertEqual(self.prepare([e],window=70,total=10),[])
    def test_depth_only_own_event(self):
        e=self.event('phone');e['behind']=True
        events=self.prepare([e]);mask=Image.new('L',c.SIZE,255)
        self.assertTrue(c.active_behind(30,events))
        self.assertFalse(c.active_behind(70,events))
        self.assertIsNone(c.compose(self.base,30,events,mask).getbbox())
        foreground=self.event('metric')
        both=self.prepare([e,foreground]);front=self.prepare([foreground])
        self.assertEqual(c.compose(self.base,30,both,mask).tobytes(),c.compose(self.base,30,front,mask).tobytes())
    def test_missing_assets_and_input_validation(self):
        e=self.event('phone');e['images']=[]
        with self.assertRaises(ValueError):self.prepare([e])
        e=self.event('map');e['images']=['/abs/missing-path.jpg']
        with self.assertRaises(ValueError):self.prepare([e])
        e=self.event('metric');e['text']=''
        with self.assertRaises(ValueError):self.prepare([e])
        e=self.event('metric');e['end']=e['start']
        with self.assertRaises(ValueError):self.prepare([e])
        e=self.event('metric')
        with self.assertRaises(ValueError):self.prepare([e,e])
    def test_asset_change_rejected(self):
        e=self.event('phone'); events=self.prepare([e])
        self.path.write_bytes(b'unrecognizable')
        with self.assertRaises(ValueError):c.compose(self.base,30,events)
    def test_long_unicode_label(self):
        e=self.event('metric');e['text']='Вид на реку — срок сдачи IV квартал 2027 года, площадь и цена уточняются'
        self.assertIsNotNone(c.compose(self.base,30,self.prepare([e])).getbbox())

if __name__=='__main__':unittest.main()
