"""Synthetic fixtures: no customer media and no HappyWan requests."""
import json
import hashlib
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'engine'))
import cinema_ai as ai


def ff(*args):
    return sp.check_output([str(v) for v in args], stderr=sp.PIPE)


def fixture(path, color, seconds, rate=30, width=180, height=320, tone=400):
    ff('ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', f'color={color}:s={width}x{height}:r={rate}:d={seconds}',
       '-f', 'lavfi', '-i', f'sine=frequency={tone}:sample_rate=48000:duration={seconds}', '-c:v', 'libx264',
       '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '96k', '-shortest', path)


def pixel(path, frame):
    return tuple(ff('ffmpeg', '-v', 'error', '-i', path, '-vf', f'select=eq(n\\,{frame}),scale=2:2',
                    '-frames:v', 1, '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-')[:3])


def audio(path):
    return ff('ffmpeg', '-v', 'error', '-i', path, '-map', '0:a', '-c', 'copy', '-f', 'md5', '-')


@unittest.skipUnless(__import__('shutil').which('ffmpeg'), 'FFmpeg required')
class AI(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.job = Path(cls.temp.name)
        cls.red, cls.blue, cls.short, cls.landscape = [cls.job / p for p in ('red.mp4','blue.mp4','short.mp4','landscape.mp4')]
        fixture(cls.red, 'red', 12)
        fixture(cls.blue, 'blue', 5, rate=25, tone=700)
        fixture(cls.short, 'blue', 4)
        fixture(cls.landscape, 'blue', 5, width=320, height=180)
        cls.reference = cls.job / 'ref.png'
        ff('ffmpeg', '-v', 'error', '-y', '-i', cls.red, '-frames:v', 1, cls.reference)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def effect(self, **kwargs):
        return {'id':'insert1','kind':'ai','start':90,'end':240,'text':'Поменяй цвет панели, сохрани кадр.',
                'images':[str(self.reference)],'behind':False, **kwargs}

    def options(self, *effects):
        return {'cinematic':True, 'cinema':list(effects)}

    def test_packet_crosses_clip_boundary_and_uses_source_offset(self):
        c = lambda p,at,start,n: {'path':str(p),'at':at,'start':start,'n':n,'z':1,
                                  'stamp':[p.stat().st_size,p.stat().st_mtime_ns]}
        d={'total':270,'clips':[c(self.red,0,1,120),c(self.blue,120,0,150)],
           'motion':{'shots':[{'a':0,'b':120,'view':[1.,0.,0.]}, {'a':120,'b':270,'view':[1.,0.,0.]}]}}
        packet=ai.prepare_packet(self.job,d,self.options(self.effect()),'insert1')
        manifest=json.loads((packet/'manifest.json').read_text())
        self.assertEqual((manifest['start_frame'],manifest['end_frame'],manifest['frames'],manifest['fps']), (90,240,150,30))
        p=packet/'source.mp4'; self.assertEqual(ai._frame_count(p),150)
        self.assertEqual(ai._sha(p),manifest['source_sha256'])
        self.assertFalse(any(s['codec_type']=='audio' for s in ai._probe(p)[1]['streams']))
        self.assertGreater(pixel(p,20)[0],200); self.assertGreater(pixel(p,40)[2],200)
        note=packet/'user-result.mp4'; note.write_bytes(b'user-owned file')
        ai.prepare_packet(self.job,d,self.options(self.effect()),'insert1')
        self.assertEqual(note.read_bytes(),b'user-owned file')
        refs=manifest['references'];self.assertEqual(ai._sha(packet/refs[0]['file']),ai._sha(self.reference))
        self.assertIn('Поменяй цвет панели',(packet/'prompt.txt').read_text())

    def test_apply_exact_boundaries_audio_and_input_unchanged(self):
        before=ai._sha(self.red)
        out=self.job/'applied.mp4'
        d={'total':360}
        self.assertTrue(ai.apply_results(d,self.options(self.effect(result=str(self.blue))),self.red,out,180))
        self.assertEqual(ai._frame_count(out),360)
        self.assertGreater(pixel(out,89)[0],200); self.assertGreater(pixel(out,90)[2],200)
        self.assertGreater(pixel(out,239)[2],200); self.assertGreater(pixel(out,240)[0],200)
        self.assertEqual(audio(out),audio(self.red));self.assertEqual(ai._sha(self.red),before)

    def test_sample_window_trims_relative_to_full_interval(self):
        sample=self.job/'sample.mp4'; fixture(sample,'red',5)
        gen=self.job/'sample-generated.mp4'
        ff('ffmpeg','-v','error','-y','-f','lavfi','-i','color=red:s=180x320:r=30:d=3',
           '-f','lavfi','-i','color=blue:s=180x320:r=30:d=2',
           '-filter_complex','[0:v][1:v]concat=n=2:v=1:a=0[v]','-map','[v]','-c:v','libx264','-pix_fmt','yuv420p',gen)
        out=self.job/'sample-out.mp4';d={'total':150,'full':360,'window':200}
        self.assertTrue(ai.apply_results(d,self.options(self.effect(result=str(gen))),sample,out,180))
        self.assertEqual(ai._frame_count(out),150)
        # This sample starts 110 frames into generation, after the red-to-blue cut.
        self.assertGreater(pixel(out,0)[2],200);self.assertGreater(pixel(out,39)[2],200)
        self.assertGreater(pixel(out,40)[0],200);self.assertEqual(audio(out),audio(sample))

    def test_invalid_result_duration_and_orientation(self):
        for invalid in (self.short,self.landscape):
            out=self.job/'invalid.mp4';out.unlink(missing_ok=True)
            with self.assertRaises(ValueError):
                ai.apply_results({'total':360},self.options(self.effect(result=str(invalid))),self.red,out,180)
            self.assertFalse(out.exists())

    def test_overlap_and_bad_identifier(self):
        d={'total':360}
        with self.assertRaisesRegex(ValueError,'перекрываться'):
            ai._effects(d,self.options(self.effect(),self.effect(id='insert2',start=120,end=270)))
        with self.assertRaises(ValueError):
            ai._effects(d,self.options(self.effect(id='../outside')))

    def test_no_result_no_output(self):
        out=self.job/'untouched.mp4';out.write_text('original')
        self.assertFalse(ai.apply_results({'total':360},self.options(self.effect()),self.red,out,180))
        self.assertEqual(out.read_text(),'original')


if __name__ == '__main__': unittest.main()
