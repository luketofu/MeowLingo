"""Check a built desktop bundle and the source artwork without launching any app."""
from pathlib import Path
import plistlib
import subprocess
import sys
from struct import unpack

src = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1]).resolve() if len(sys.argv)>1 else src/'dist/MeowLingo.app'
contents = app/'Contents'
meta = plistlib.loads((contents/'Info.plist').read_bytes())
assert app.name == 'MeowLingo.app' and meta['CFBundleExecutable']=='MeowLingo'
assert meta['CFBundleIdentifier']=='com.luke.LiveTranslator'
assert meta['CFBundleDisplayName']==meta['CFBundleName']=='MeowLingo'
assert not meta.get('LSUIElement') and not meta.get('LSBackgroundOnly')
assert meta['NSHumanReadableCopyright']=='Made by Luke'
assert all(meta['NS'+key+'UsageDescription'] for key in ['Camera','Microphone','AudioCapture','SpeechRecognition','SystemExtension'])
binary=contents/'MacOS'/meta['CFBundleExecutable']
# Xcode's preview-enabled Debug executable loads the application code from
# this adjacent library. Release and the shell build are single executables.
debug_library=binary.with_suffix('.debug.dylib')
implementation=debug_library if debug_library.is_file() else binary
assert binary.is_file() and binary.stat().st_mode & 0o111
libs=subprocess.check_output(['otool','-L',str(implementation)],text=True)
for fw in ['SwiftUI','AppKit','AVFoundation','Speech','CoreAudio','AudioToolbox','CoreMediaIO']:
    assert '/'+fw+'.framework/' in libs,fw
symbols=subprocess.check_output(['nm','-u',str(implementation)],text=True)
assert all(name in symbols for name in ('_AudioUnitRender','_AudioOutputUnitStart','_AudioOutputUnitStop'))
assert 'AVCaptureAudioDataOutput' not in symbols
print('PASS input audio unit linked and legacy microphone session removed')
assert '/WebKit.framework/' not in libs and '/ScreenCaptureKit.framework/' not in libs
assert b'AudioHardwareCreateProcessTap' in implementation.read_bytes() and b'CGPreflightScreenCaptureAccess' in implementation.read_bytes()
res=contents/'Resources'
assert not (res/'web').exists() and not (res/'server.py').exists()
for name in ['index.html','queue.js','engine.js','meowlingo.png']:
    assert (res/'Bridge'/name).read_bytes()==(src/'Bridge'/name).read_bytes()
assert 'globalThis.Translator' in (res/'Bridge/engine.js').read_text()
print('PASS native SwiftUI application, desktop permissions, saved identity and Chrome model companion')
eid=meta['CFBundleIdentifier']+'.Camera'
ext=contents/'Library/SystemExtensions'/(eid+'.systemextension')/'Contents'
info=plistlib.loads((ext/'Info.plist').read_bytes())
assert info['CFBundleIdentifier']==eid and info['CFBundlePackageType']=='SYSX'
assert info['CFBundleDisplayName']=='MeowCam'
assert info['CFBundleVersion']==meta['CFBundleVersion']
assert info['CMIOExtension']['CMIOExtensionMachServiceName'].endswith('.'+eid)
assert b'MeowCam' in (ext/'MacOS'/info['CFBundleExecutable']).read_bytes()
subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
print('PASS embedded MeowCam and signature integrity. Registration requires a provisioned build.')
art=src/'Packaging'
def dimensions(data):
    assert data[:8]==b'\x89PNG\r\n\x1a\n'
    return unpack('>II',data[16:24])
for name,shape in [('Photograph',(412,612)),('MeowLingo',(1024,1024)),('MeowLingo-4x3',(1024,768))]:
    assert dimensions((art/(name+'.png')).read_bytes())==shape
assert (res/'MeowLingoMark.png').read_bytes()==(art/'MeowLingoMark.png').read_bytes()
icon=(res/meta['CFBundleIconFile']).read_bytes()
assert icon==(art/'MeowLingo.icns').read_bytes()
assert unpack('>4sI',icon[:8])==(b'icns',len(icon))
tags={}
i=8
while i<len(icon):
    tag,size=unpack('>4sI',icon[i:i+8])
    assert size>8 and i+size<=len(icon) and tag not in tags
    tags[tag]=icon[i+8:i+size]
    i+=size
assert len(tags)==10
for size,one,two in [(16,b'icp4',b'ic11'),(32,b'icp5',b'ic12'),(128,b'ic07',b'ic13'),(256,b'ic08',b'ic14'),(512,b'ic09',b'ic10')]:
    for n,tag,suffix in [(size,one,''),(size*2,two,'@2x')]:
        assert dimensions(tags[tag])==(n,n)
        assert tags[tag]==(art/'MeowLingo.iconset'/f'icon_{size}x{size}{suffix}.png').read_bytes()
print('PASS original image dimensions, square and 4:3 crops, all ten packaged ICNS images')
