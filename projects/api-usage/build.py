from pathlib import Path
import subprocess, tempfile, plistlib, datetime, shutil
import updater_build
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'shared/ToolboxKit'))
import toolbox_build as kit
root=Path(__file__).resolve().parent
version='1.5.4'
stage=Path(tempfile.mkdtemp(prefix='api-usage-build-'))
app=stage/'API用量卡片.app'; contents=app/'Contents'; binary=contents/'MacOS'; res=contents/'Resources'
binary.mkdir(parents=True); res.mkdir()
def run(*args): subprocess.run([str(a) for a in args],check=True)
run('xcrun','swiftc','-parse-as-library','-O','-target','arm64-apple-macos14.0',*kit.sources(root, api=True),'-o',binary/'APIUsageCard','-framework','AppKit','-framework','SwiftUI','-framework','Security','-framework','ServiceManagement','-framework','WebKit',*kit.flags('arm64'), *updater_build.compile_flags(root))
run('xcrun','swift',root/'Assets/GenerateIcon.swift',stage/'AppIcon.iconset')
run('iconutil','-c','icns',stage/'AppIcon.iconset','-o',res/'AppIcon.icns')
info=dict(ToolboxProtocolVersion=2,CFBundleIdentifier='local.homeatlas.APIUsage',CFBundleExecutable='APIUsageCard',CFBundleName='API用量卡片',CFBundleDisplayName='API用量卡片',CFBundlePackageType='APPL',CFBundleShortVersionString=version,CFBundleVersion=datetime.datetime.now().strftime('%Y%m%d%H%M%S'),CFBundleIconFile='AppIcon',LSMinimumSystemVersion='14.0',LSUIElement=True,NSHighResolutionCapable=True)
(contents/'Info.plist').write_bytes(plistlib.dumps(info))
updater_build.finish(root, app)
out=root/'交付'; out.mkdir(exist_ok=True)
archive=out/f'API用量卡片-{version}-macOS.zip'
run('ditto','-c','-k','--norsrc','--keepParent',app,archive)
import json
(out/'build-result.json').write_text(json.dumps({'app':str(app),'archive':str(archive)},ensure_ascii=False))
print(app)
