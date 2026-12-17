#!/usr/bin/env python3
"""Build only the public desktop suite. Does not install or register apps."""
import argparse
import concurrent.futures
import datetime
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
KIT = ROOT.parent / 'shared' / 'ToolboxKit'
VERSION = '2.0.8'
PROJECTS = {
    'Home': ('home-overview', 'HomeEnergy'),
    'Vitals': ('mac-vitals', 'MacVitals'),
    'Nikki': ('nikki-card', 'NikkiMonitor'),
    'FlClash': ('vpn-card', 'FlClashMonitor'),
    'Codex': ('codex-resets', 'CodexResets'),
    'Calendar': ('lunar-calendar', 'LunarCalendar'),
    'API': ('api-usage', 'APIUsage'),
}
DEFAULT = HERE / 'build'
import sys
sys.path.insert(0, str(HERE.parent))
import updater_build
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--module', choices=['Core',*PROJECTS])
parser.add_argument('--release', action='store_true')
parser.add_argument('--output', type=Path, default=DEFAULT)
parser.add_argument('--arch', choices=['arm64'], default='arm64')
args = parser.parse_args()
OUT = args.output.resolve()/args.arch/('release' if args.release else 'debug')
OUT.mkdir(parents=True, exist_ok=True)
FLAGS = ['xcrun','swiftc','-target',args.arch+'-apple-macosx14.0','-swift-version','5',
         '-parse-as-library','-D','UNIFIED_DESK','-I',OUT,'-module-cache-path',Path(tempfile.gettempdir())/'desktop-toolbox-swift-modules',
         '-whole-module-optimization','-O' if args.release else '-Onone']
def run(*argv):
    subprocess.run(list(map(str,argv)),check=True)

def digest(paths, key):
    h=hashlib.sha256(key.encode())
    for p in paths:
        h.update(p.name.encode())
        h.update(p.read_bytes())
    return h.hexdigest()

def library(name, files, requires):
    archive=OUT/('lib'+name+'.a')
    module=OUT/(name+'.swiftmodule')
    stamp=OUT/(name+'.digest')
    with (OUT/(name+'.lock')).open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        sig=digest(files+[OUT/(r+'.digest') for r in requires],str(FLAGS)+name+compiler)
        if archive.exists() and module.exists() and stamp.exists() and stamp.read_text()==sig:
            return archive
        stamp.write_text('')
        run(*FLAGS,'-emit-library','-static','-module-name',name,'-emit-module','-emit-module-path',module,*files,'-o',archive)
        stamp.write_text(sig)
        print('已编译',name,flush=True)
    return archive

def lines(path):
    return {x.strip() for x in path.read_text().splitlines() if x.strip() and not x.startswith('#')} if path.exists() else set()

def card(name):
    folder,suffix=PROJECTS[name]
    root=ROOT/folder
    extra=root/'Hosted'
    excluded=({'Widget.swift','AppSettings.swift','MenuCustomization.swift','StatusPopover.swift'} |
              lines(extra/'exclude.txt')) - lines(extra/'include.txt')
    if not (extra/'Module.swift').is_file():
        raise RuntimeError(f'{name} 缺少 Hosted/Module.swift')
    stage=OUT/('Sources-'+name)
    stage.mkdir(exist_ok=True)
    generated=stage/'ModuleDefaults.swift'
    generated.write_text('import Foundation\nimport DeskCore\nenum DeskDefaults { static let current = DeskPreferences.store("local.homeatlas.'+suffix+'") }\n')
    with generated.open('a') as declarations:
        declarations.write('typealias CardAnimationTimeline = DeskCore.DeskAnimationTimeline\n')
    inputs=[generated]
    for p in sorted((root/'Sources').glob('*.swift'))+sorted(extra.glob('*.swift')):
        if p.parent!=extra and p.name in excluded: continue
        dest=stage/p.name
        if dest in inputs: raise ValueError('Duplicate: '+str(p))
        # Existing stand-alone files use .standard. Bind only their explicit
        # UserDefaults references to this module's private domain in the build tree.
        s=p.read_text().replace('UserDefaults.standard','DeskDefaults.current')
        s=re.sub(r'(:\s*UserDefaults\s*=\s*)\.standard\b',r'\1DeskDefaults.current',s)
        dest.write_text('import DeskCore\n'+s)
        inputs.append(dest)
    return library('Card'+name,inputs,['ToolboxKit','DeskCore'])

def assemble(archives, app):
    binary=app/'Contents/MacOS'
    resources=app/'Contents/Resources'
    for d in (binary,resources): d.mkdir(parents=True,exist_ok=True)
    run(*FLAGS,'-module-name','UnifiedToolbox',*sorted((HERE/'Host').glob('*.swift')), KIT/'Adapters/AppUpdater.swift', *updater_build.compile_flags(HERE),
        *archives,'-Xlinker','-dead_strip','-Xlinker','-S','-o',binary/'HomeAtlasToolbox')
    binary_bytes=(binary/'HomeAtlasToolbox').read_bytes()
    forbidden=(b'local.homeatlas.toolbox.query.v2', b'local.homeatlas.startup.command.v1',
               b'local.homeatlas.duck.impact.v1', b'calendar-weather.json', b'calendar-birthday.json',
               b'127.0.0.1:18763', b'127.0.0.1:18765', b'127.0.0.1:18766')
    if any(legacy in binary_bytes for legacy in forbidden):
        raise RuntimeError('发现旧版跨卡片通信入口')
    for folder in ['home-overview','mac-vitals','lunar-calendar']:
        for src in (ROOT/folder/'Resources').iterdir():
            target=resources/src.name
            if src.is_dir() and src.name in ('WeatherIcons','WeatherTextures'):
                shutil.copytree(src,target,dirs_exist_ok=True,ignore=shutil.ignore_patterns('.DS_Store'))
            elif src.is_file() and src.suffix in ('.png','.js'):
                if folder=='mac-vitals' and (ROOT/'home-overview/Resources'/src.name).is_file():
                    if src.read_bytes()!=(ROOT/'home-overview/Resources'/src.name).read_bytes():
                        raise ValueError('同名资源不一致 '+src.name)
                    continue
                shutil.copyfile(src,target)
    shutil.copy(ROOT/'nikki-card/Assets/AppIcon.icns',resources/'NikkiIcon.icns')
    shutil.copytree(ROOT/'nikki-card/Assets/SiteIcons',resources/'SiteIcons',dirs_exist_ok=True)
    for src,name in [('mac-vitals/Vendor/macmon','macmon'),('mac-vitals/Vendor/LICENSE','macmon-LICENSE'),('codex-resets/Assets/ElectricBorder-MIT.txt','ElectricBorder-MIT.txt')]:
        shutil.copy(ROOT/src,resources/name)
    iconset=OUT/'AppIcon.iconset'
    if not (resources/'AppIcon.icns').exists():
        run('xcrun','swift',HERE.parent/'Assets/GenerateIcon.swift',iconset)
        run('iconutil','-c','icns',iconset,'-o',resources/'AppIcon.icns')
    info=dict(CFBundleIdentifier='local.homeatlas.DesktopSuite', CFBundleExecutable='HomeAtlasToolbox',
        CFBundleDisplayName='桌面工具箱', CFBundleName='桌面工具箱', CFBundlePackageType='APPL',
        CFBundleShortVersionString=VERSION, CFBundleVersion=datetime.datetime.now().strftime('%Y%m%d%H%M%S'),
        CFBundleIconFile='AppIcon', LSMinimumSystemVersion='14.0', LSUIElement=True, NSHighResolutionCapable=True,
        NSContactsUsageDescription='按你的选择读取或更新联系人的生日。',
        NSCalendarsWriteOnlyAccessUsageDescription='将你保存的日程添加到日历。',
        NSLocationUsageDescription='为万年历提供当前位置的天气。',NSLocationWhenInUseUsageDescription='为万年历提供当前位置的天气。',
        NSLocalNetworkUsageDescription='按你的设置连接家庭概览和局域网代理控制器。',
        NSAppTransportSecurity=dict(NSAllowsLocalNetworking=True))
    (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    # Seal a fresh bundle only after every resource and the final plist are in place.
    run('/usr/bin/xattr','-cr',app)
    signer='-'
    helper=resources/'macmon'
    run('/usr/bin/codesign','--force','--sign',signer,'--timestamp=none',helper)
    run('/usr/bin/codesign','--verify','--strict',helper)
    # Keep the public distribution independent of any machine-specific identity.
    os.environ['WIDGET_CODE_SIGN_IDENTITY'] = signer
    updater_build.finish(HERE,app)

def bundle(archives):
    app=OUT/'桌面工具箱统一版.app'
    with tempfile.TemporaryDirectory(prefix='.assembling-',dir=OUT) as tmp:
        staged=Path(tmp)/app.name
        assemble(archives,staged)
        # Never clear attributes on an existing output, or replace it on a signing failure.
        if app.is_symlink():
            raise RuntimeError('拒绝替换指向其他位置的应用链接')
        if app.exists():
            old=plistlib.loads((app/'Contents/Info.plist').read_bytes())
            if old.get('CFBundleIdentifier') != 'local.homeatlas.DesktopSuite':
                raise RuntimeError('构建目录里包含其他应用')
            previous=OUT/('.previous-'+Path(tmp).name)
            app.rename(previous)
            try:
                staged.rename(app)
            except BaseException:
                previous.rename(app)
                raise
            shutil.rmtree(previous)
        else:
            staged.rename(app)
    print(app)

compiler=subprocess.check_output(['xcrun','swiftc','--version'],stderr=subprocess.STDOUT,text=True)
def host_kit():
    # Keep the shared checkout identical to the public package. The unified
    # target uses only layout primitives and the drawing gate. The first
    # stand-alone declaration marks the boundary. Fail closed on refactors.
    source=KIT/'Sources/ToolboxKit'
    selected=[]
    for file, boundary in [('Layout.swift', 'public struct ToolboxPosition:'),
                           ('CardVisibility.swift', 'struct WaterGeometry:')]:
        code=(source/file).read_text()
        if code.count(boundary)!=1:
            raise RuntimeError('需重新核对单品模块的边界 '+file)
        part=code.partition(boundary)[0].rstrip().splitlines()
        while part and part[-1].lstrip().startswith('//'): part.pop()
        body='\n'.join(part)+'\n'
        if any(x in body for x in ('DistributedNotificationCenter','ToolboxWire','CardWaterCache')):
            raise RuntimeError('发现不应链接的单品通信依赖 '+file)
        path=OUT/('InProcess'+file)
        if not path.exists() or body!=path.read_text():path.write_text(body)
        selected.append(path)
    return library('ToolboxKit',selected,[])

kit=host_kit()
core=library('DeskCore',sorted((HERE/'Core').glob('*.swift')),['ToolboxKit'])
if args.module:
    if args.module!='Core':card(args.module)
else:
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        archives=list(pool.map(card,PROJECTS))
    bundle(archives+[core,kit])
