#!/usr/bin/env python3
from pathlib import Path
import updater_build
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'shared/ToolboxKit'))
import toolbox_build as kit
import subprocess,plistlib,datetime,shutil,tempfile,json
root=Path(__file__).resolve().parent
out=root/'交付';out.mkdir(exist_ok=True)
stage=Path(tempfile.mkdtemp(prefix='homeatlas-toolbox-build-'));app=stage/'桌面工具箱.app';contents=app/'Contents';binary=contents/'MacOS';resources=contents/'Resources'
modcache=stage/'ModuleCache';modcache.mkdir(parents=True,exist_ok=True)
binary.mkdir(parents=True,exist_ok=True);resources.mkdir(exist_ok=True)
def run(*args):subprocess.run(list(map(str,args)),check=True)
sdk=subprocess.check_output(['xcrun','--sdk','macosx','--show-sdk-path'],text=True).strip()
sources=kit.sources(root)
slices=[]
for arch in ('arm64','x86_64'):
    out_bin=stage/f'HomeAtlasToolbox-{arch}'
    run('xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','-O','-target',f'{arch}-apple-macos14.0','-sdk',sdk,*sources,'-o',out_bin,'-framework','AppKit','-framework','SwiftUI','-framework','ServiceManagement',*kit.flags(arch), *updater_build.compile_flags(root))
    slices.append(out_bin)
run('lipo','-create',*slices,'-output',binary/'HomeAtlasToolbox')
iconset=stage/'AppIcon.iconset'
run('xcrun','swift','-module-cache-path',modcache,root/'Assets/GenerateIcon.swift',iconset)
run('iconutil','-c','icns',iconset,'-o',resources/'AppIcon.icns')
info=dict(ToolboxProtocolVersion=2,CFBundleIdentifier='local.homeatlas.Toolbox',CFBundleExecutable='HomeAtlasToolbox',CFBundleName='桌面工具箱',CFBundleDisplayName='桌面工具箱',CFBundlePackageType='APPL',CFBundleShortVersionString='1.2.2',CFBundleVersion=datetime.datetime.now().strftime('%Y%m%d%H%M%S'),CFBundleIconFile='AppIcon',LSMinimumSystemVersion='14.0',LSUIElement=False,NSHighResolutionCapable=True)
(contents/'Info.plist').write_bytes(plistlib.dumps(info))
run('xattr','-cr',app)
run('codesign','--force','--sign','-',app)
updater_build.finish(root,app)
run('codesign','--verify','--deep','--strict',app)
run('ditto','-c','-k','--norsrc','--keepParent',app,out/'HomeAtlasToolbox-1.2.2-macOS.zip')
(out/'build-result.json').write_text(json.dumps({'app':str(app),'archive':str(out/'HomeAtlasToolbox-1.2.2-macOS.zip')},ensure_ascii=False))
print(app)
