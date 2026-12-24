"""Static checks only. No apps are launched. No calls are joined."""
from pathlib import Path
import plistlib
locations = [Path('/Applications'), Path.home()/'Applications']
wanted = {
    'WeChat':['com.tencent.xinWeChat','com.tencent.WeChat'],
    'Discord':['com.hnc.Discord'],
    'Zoom':['us.zoom.xos'],
    'Meet via Chrome':['com.google.Chrome'],
    'Microsoft Teams':['com.microsoft.teams2','com.microsoft.teams'],
    'WhatsApp':['net.whatsapp.WhatsApp','com.whatsapp.WhatsApp'],
}
apps={}
for root in locations:
    for file in root.glob('*.app/Contents/Info.plist'):
        try:
            info=plistlib.loads(file.read_bytes())
            if info.get('CFBundleIdentifier') in {bid for ids in wanted.values() for bid in ids}:
                apps[info['CFBundleIdentifier']]=info
        except (OSError,ValueError,plistlib.InvalidFileException):
            continue
for label,ids in wanted.items():
    found=next((apps[bid] for bid in ids if bid in apps),None)
    if not found:
        print(label,'| no local installation found')
        continue
    print(label,'|',found['CFBundleShortVersionString'],'| camera usage description',bool(found.get('NSCameraUsageDescription')),'|',found['CFBundleIdentifier'])
