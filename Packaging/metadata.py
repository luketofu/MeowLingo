"""Generate the bundle metadata and entitlements for a local or provisioned build."""
import sys,plistlib,os,pathlib
root=pathlib.Path(sys.argv[1])
group=sys.argv[2]
signed=group!='LOCAL'
app_id='com.luke.LiveTranslator'
ext_id=app_id+'.Camera'
def info(identifier,name,exe,kind):
    return dict(CFBundleIdentifier=identifier,CFBundleDisplayName=name,CFBundleName=name,
                CFBundleExecutable=exe,CFBundleShortVersionString='2.2.3',CFBundleVersion=os.environ.get('BUILD_NUMBER','6'),
                CFBundlePackageType=kind,LSMinimumSystemVersion='26.0',CFBundleInfoDictionaryVersion='6.0',
                NSHumanReadableCopyright='Made by Luke')
def save(file,d):
    with open(root/file,'wb') as f:plistlib.dump(d,f)
app=info(app_id,'MeowLingo','MeowLingo','APPL')
app.update(CFBundleGetInfoString='Speak freely. Understand everyone. Made by Luke.',
           LSApplicationCategoryType='public.app-category.utilities',
           NSCameraUsageDescription='Show the selected camera and compose translated subtitles.',
           NSMicrophoneUsageDescription='Recognize your voice locally for outgoing captions.',
           NSAudioCaptureUsageDescription='Capture audio from your selected calling app or system audio for on-device captions. No screen images or recordings are saved.',
           NSSpeechRecognitionUsageDescription='Transcribe the selected audio on this Mac.',
           NSSystemExtensionUsageDescription='Enable the MeowCam video device for calls.',
           NSCameraUseContinuityCameraDeviceType=True,NSHighResolutionCapable=True,
           CFBundleIconFile='MeowLingo.icns',SignedCamera=signed)
save('app.plist',app)
camera=info(ext_id,'MeowCam',ext_id,'SYSX')
camera.update(CMIOExtension={'CMIOExtensionMachServiceName':group+'.'+ext_id},
              NSSystemExtensionUsageDescription='Provide composited video as MeowCam.')
save('camera.plist',camera)
common={'com.apple.security.application-groups':[group+'.'+ext_id]}
for target,identifier,extra in [('app',app_id,{'com.apple.developer.system-extension.install':True,
                                            'com.apple.security.device.camera':True,'com.apple.security.device.audio-input':True}),
                               ('camera',ext_id,{'com.apple.security.app-sandbox':True})]:
    save(target+'.entitlements',{**common,**extra,'com.apple.developer.team-identifier':group,
        'com.apple.application-identifier':group+'.'+identifier})
