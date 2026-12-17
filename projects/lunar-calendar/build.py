#!/usr/bin/env python3
"""Build the standalone macOS app and WidgetKit extension without dependencies.

By default this only builds and packages the app. Pass --install explicitly to
copy and register the result in ~/Applications. It never stops other apps.
"""
import argparse
import datetime
import hashlib
import json
import pathlib
import plistlib
import shutil
import subprocess
import tempfile

import updater_build
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'shared/ToolboxKit'))
import toolbox_build as kit

ROOT = pathlib.Path(__file__).resolve().parent
PROJECT = ROOT / 'LunarCalendar.xcodeproj'
APP_NAME = '万年历'
APP_TARGET = 'LunarCalendar'
WIDGET_NAME = 'LunarCalendarWidget'
BUNDLE_ID = 'local.homeatlas.LunarCalendar'


def run(arguments, **kwargs):
    return subprocess.run([str(argument) for argument in arguments], check=True, **kwargs)


def generate_project():
    PROJECT.mkdir(exist_ok=True)
    objects = {}

    def ident(name):
        return hashlib.sha256(name.encode()).hexdigest()[:24].upper()

    def obj(name, value):
        key = ident(name)
        objects[key] = value
        return key

    def q(value):
        return '"' + str(value).replace('\\', '\\\\').replace('"', '\\"') + '"'

    def arr(values):
        return '(' + ', '.join(values) + ')'

    def d(values):
        return '{ ' + ' '.join(key + ' = ' + value + ';' for key, value in values.items()) + ' }'

    source_names = ['ToolboxBridge.swift', 'CardUpdateMenu.swift', 'AppSettings.swift', 'CalendarSettings.swift', 'AppUpdater.swift', 'StatusPopover.swift', 'WidgetSelfRepair.swift', 'MenuCustomization.swift', 'SolarTerms.swift', 'Model.swift', 'SharedState.swift', 'CalendarSyncModel.swift', 'CalendarSyncFiles.swift', 'CalendarCloudSync.swift', 'CalendarCard.swift', 'CalendarWeather.swift', 'MetWeather.swift', 'CalendarWeatherLocation.swift', 'CalendarWeatherTrend.swift', 'CalendarDesktopCard.swift', 'WeatherAtmosphere.swift', 'LiveDesktopCard.swift', 'Host.swift', 'AppFeatures.swift', 'Widget.swift']
    for name in source_names:
        obj(name, d({'isa': 'PBXFileReference', 'lastKnownFileType': 'sourcecode.swift',
                     'path': q(kit.project_path(ROOT, name)), 'sourceTree': q('<group>')}))
    obj('app-product', d({'isa': 'PBXFileReference', 'explicitFileType': 'wrapper.application',
                         'path': q(APP_NAME + '.app'), 'sourceTree': 'BUILT_PRODUCTS_DIR'}))
    obj('widget-product', d({'isa': 'PBXFileReference', 'explicitFileType': 'wrapper.app-extension',
                            'path': q(WIDGET_NAME + '.appex'), 'sourceTree': 'BUILT_PRODUCTS_DIR'}))
    obj('products', d({'isa': 'PBXGroup', 'children': arr([ident('app-product'), ident('widget-product')]),
                      'name': 'Products', 'sourceTree': q('<group>')}))
    obj('icon-file', d({'isa': 'PBXFileReference', 'lastKnownFileType': 'image.icns',
                       'path': q('Assets/AppIcon.icns'), 'sourceTree': q('<group>')}))
    obj('main-group', d({'isa': 'PBXGroup', 'children': arr([ident(name) for name in source_names + ['icon-file', 'license-file', 'weather-icons', 'weather-textures', 'catalog-file', 'products']]),
                        'sourceTree': q('<group>')}))
    obj('catalog-file', d({'isa': 'PBXFileReference', 'lastKnownFileType': 'folder.assetcatalog', 'path': q('Assets/Assets.xcassets'), 'sourceTree': q('<group>')}))
    obj('catalog-app', d({'isa': 'PBXBuildFile', 'fileRef': ident('catalog-file')}))
    obj('catalog-widget', d({'isa': 'PBXBuildFile', 'fileRef': ident('catalog-file')}))
    obj('widget-resources', d({'isa': 'PBXResourcesBuildPhase', 'buildActionMask': '2147483647', 'files': arr([ident('catalog-widget')]), 'runOnlyForDeploymentPostprocessing': '0'}))
    obj('license-file', d({'isa': 'PBXFileReference', 'lastKnownFileType': 'text', 'path': q('THIRD-PARTY-NOTICES.txt'), 'sourceTree': q('<group>')}))
    obj('license-build', d({'isa': 'PBXBuildFile', 'fileRef': ident('license-file')}))
    obj('icon-build', d({'isa': 'PBXBuildFile', 'fileRef': ident('icon-file')}))
    obj('weather-icons', d({'isa':'PBXFileReference', 'lastKnownFileType':'folder', 'path':q('Resources/WeatherIcons'), 'sourceTree':q('<group>')}))
    obj('weather-textures', d({'isa':'PBXFileReference','lastKnownFileType':'folder','path':q('Resources/WeatherTextures'),'sourceTree':q('<group>')}))
    obj('weather-textures-build', d({'isa':'PBXBuildFile','fileRef':ident('weather-textures')}))
    obj('weather-build', d({'isa':'PBXBuildFile', 'fileRef':ident('weather-icons')}))
    obj('app-resources', d({'isa': 'PBXResourcesBuildPhase', 'buildActionMask': '2147483647',
                           'files': arr([ident('icon-build'),ident('license-build'),ident('catalog-app'),ident('weather-build'),ident('weather-textures-build')]), 'runOnlyForDeploymentPostprocessing': '0'}))

    target_sources = [('app', ['ToolboxBridge.swift', 'CardUpdateMenu.swift', 'AppSettings.swift', 'CalendarSettings.swift', 'AppUpdater.swift', 'StatusPopover.swift', 'WidgetSelfRepair.swift', 'MenuCustomization.swift', 'SolarTerms.swift', 'Model.swift', 'SharedState.swift', 'CalendarSyncModel.swift', 'CalendarSyncFiles.swift', 'CalendarCloudSync.swift', 'CalendarCard.swift', 'CalendarWeather.swift', 'MetWeather.swift', 'CalendarWeatherLocation.swift', 'CalendarWeatherTrend.swift', 'CalendarDesktopCard.swift', 'WeatherAtmosphere.swift', 'LiveDesktopCard.swift', 'Host.swift', 'AppFeatures.swift']),
                      ('widget', ['SolarTerms.swift', 'Model.swift', 'SharedState.swift', 'CalendarCard.swift', 'Widget.swift'])]
    for target, files in target_sources:
        is_widget = target == 'widget'
        builds = [obj(target + '-' + name, d({'isa': 'PBXBuildFile', 'fileRef': ident(name)})) for name in files]
        obj(target + '-sources', d({'isa': 'PBXSourcesBuildPhase', 'buildActionMask': '2147483647',
                                   'files': arr(builds), 'runOnlyForDeploymentPostprocessing': '0'}))
        obj(target + '-frameworks', d({'isa': 'PBXFrameworksBuildPhase', 'buildActionMask': '2147483647',
                                      'files': '()', 'runOnlyForDeploymentPostprocessing': '0'}))
        settings = {
            'PRODUCT_NAME': q(WIDGET_NAME if is_widget else APP_NAME),
            'PRODUCT_BUNDLE_IDENTIFIER': q(BUNDLE_ID + ('.Widget' if is_widget else '')),
            'INFOPLIST_FILE': q(target + '-Info.plist'),
            'CODE_SIGN_STYLE': 'Manual', 'CODE_SIGN_IDENTITY': q('-'), 'CODE_SIGNING_ALLOWED': 'YES',
            'ENABLE_APP_SANDBOX': 'YES' if is_widget else 'NO',
            'CODE_SIGN_ENTITLEMENTS': q(target + '.entitlements'),
            'LD_RUNPATH_SEARCH_PATHS': q('$(inherited) @executable_path/../Frameworks' +
                                       (' @executable_path/../../../../Frameworks' if is_widget else '')),
            'SWIFT_VERSION': '5.0', 'MACOSX_DEPLOYMENT_TARGET': '14.0', 'SDKROOT': 'macosx',
            'ASSETCATALOG_COMPILER_APPICON_NAME': 'AppIcon',
            'GENERATE_INFOPLIST_FILE': 'NO', 'ENABLE_HARDENED_RUNTIME': 'NO',
            'SWIFT_EMIT_LOC_STRINGS': 'YES', 'ALWAYS_SEARCH_USER_PATHS': 'NO',
            'SKIP_INSTALL': 'YES' if is_widget else 'NO',
        }
        if not is_widget:
            settings.update(updater_build.xcode_settings(ROOT, q))
            kit.xcode(settings, q, ('arm64', 'x86_64'))
        if is_widget:
            settings['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
            settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'WIDGET_EXTENSION'
        configs = [obj(target + '-' + config, d({'isa': 'XCBuildConfiguration', 'buildSettings': d(settings), 'name': config}))
                   for config in ['Debug', 'Release']]
        obj(target + '-configs', d({'isa': 'XCConfigurationList', 'buildConfigurations': arr(configs),
                                   'defaultConfigurationIsVisible': '0', 'defaultConfigurationName': 'Release'}))

    obj('embed-build', d({'isa': 'PBXBuildFile', 'fileRef': ident('widget-product'),
                         'settings': d({'ATTRIBUTES': arr(['RemoveHeadersOnCopy'])})}))
    obj('embed', d({'isa': 'PBXCopyFilesBuildPhase', 'buildActionMask': '2147483647', 'dstPath': q(''),
                   'dstSubfolderSpec': '13', 'files': arr([ident('embed-build')]),
                   'name': q('Embed App Extensions'), 'runOnlyForDeploymentPostprocessing': '0'}))
    obj('proxy', d({'isa': 'PBXContainerItemProxy', 'containerPortal': ident('project'), 'proxyType': '1',
                   'remoteGlobalIDString': ident('widget-target'), 'remoteInfo': WIDGET_NAME}))
    obj('dependency', d({'isa': 'PBXTargetDependency', 'target': ident('widget-target'), 'targetProxy': ident('proxy')}))
    for target in ['app', 'widget']:
        phases = [ident(target + '-sources'), ident(target + '-frameworks')]
        if target == 'app':
            phases += [ident('app-resources'), ident('embed')]
        else:
            phases += [ident('widget-resources')]
        name = APP_TARGET if target == 'app' else WIDGET_NAME
        obj(target + '-target', d({
            'isa': 'PBXNativeTarget', 'buildConfigurationList': ident(target + '-configs'),
            'buildPhases': arr(phases), 'buildRules': '()',
            'dependencies': arr([ident('dependency')] if target == 'app' else []),
            'name': name, 'productName': name, 'productReference': ident(target + '-product'),
            'productType': q('com.apple.product-type.application' if target == 'app' else 'com.apple.product-type.app-extension'),
        }))
    project_settings = {'SWIFT_VERSION': '5.0', 'MACOSX_DEPLOYMENT_TARGET': '14.0', 'SDKROOT': 'macosx', 'ARCHS': q('arm64 x86_64')}
    configs = [obj('project-' + config, d({'isa': 'XCBuildConfiguration', 'buildSettings': d(project_settings), 'name': config}))
               for config in ['Debug', 'Release']]
    obj('project-configs', d({'isa': 'XCConfigurationList', 'buildConfigurations': arr(configs),
                            'defaultConfigurationIsVisible': '0', 'defaultConfigurationName': 'Release'}))
    obj('project', d({
        'isa': 'PBXProject', 'attributes': d({'LastUpgradeCheck': '2700'}),
        'buildConfigurationList': ident('project-configs'), 'compatibilityVersion': q('Xcode 14.0'),
        'developmentRegion': 'zh-Hans', 'hasScannedForEncodings': '0', 'knownRegions': arr(['en', q('zh-Hans')]),
        'mainGroup': ident('main-group'), 'productRefGroup': ident('products'), 'projectDirPath': q(''),
        'projectRoot': q(''), 'targets': arr([ident('app-target'), ident('widget-target')]),
    }))
    (PROJECT / 'project.pbxproj').write_text('// !$*UTF8*$!\n' + d({
        'archiveVersion': '1', 'classes': '{}', 'objectVersion': '56', 'objects': d(objects), 'rootObject': ident('project'),
    }), encoding='utf-8')

    common = {
        'CFBundleDevelopmentRegion': 'zh_CN', 'CFBundleShortVersionString': '1.5.3',
        'CFBundleVersion': datetime.datetime.now().strftime('%Y%m%d%H%M%S'),
        'CFBundleExecutable': '$(EXECUTABLE_NAME)', 'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)',
        'CFBundleName': '$(PRODUCT_NAME)', 'LSMinimumSystemVersion': '14.0',
    }
    app = dict(common, ToolboxProtocolVersion=2, CFBundlePackageType='APPL', CFBundleDisplayName=APP_NAME,
               NSLocationUsageDescription='按所在区县显示当前天气、湿度与空气质量，不持续跟踪位置。', NSLocationWhenInUseUsageDescription='按所在区县显示当前天气、湿度与空气质量，不持续跟踪位置。', NSAppTransportSecurity={'NSAllowsLocalNetworking':True}, CFBundleIconFile='AppIcon', LSUIElement=True, NSPrincipalClass='NSApplication', NSCalendarsWriteOnlyAccessUsageDescription='将你在万年历填写的日程添加到系统默认日历，不读取其他日程。', NSContactsUsageDescription='将你选定的公历或农历生日写入指定联系人，已有生日会先请你确认替换。',
               CFBundleURLTypes=[{'CFBundleURLName': BUNDLE_ID + '.navigation',
                                  'CFBundleURLSchemes': ['lunarcalendar']}])
    widget = dict(common, CFBundlePackageType='XPC!', CFBundleDisplayName=APP_NAME,
                  NSExtension={'NSExtensionPointIdentifier': 'com.apple.widgetkit-extension'})
    configurations = [
        ('app-Info.plist', app), ('widget-Info.plist', widget), ('app.entitlements', {}),
        ('widget.entitlements', {'com.apple.security.app-sandbox': True, 'com.apple.security.network.client': True}),
    ]
    for name, value in configurations:
        (ROOT / name).write_bytes(plistlib.dumps(value))


def generate_icon():
    script = ROOT / 'Assets/GenerateIcon.swift'
    icon = ROOT / 'Assets/AppIcon.icns'
    if not icon.exists() or icon.stat().st_mtime < script.stat().st_mtime:
        run(['xcrun', 'swift', script, ROOT / 'Assets'], cwd=ROOT)
        run(['iconutil', '-c', 'icns', ROOT / 'Assets/AppIcon.iconset', '-o', icon])


    catalog=ROOT / 'Assets/Assets.xcassets'
    appicon=catalog / 'AppIcon.appiconset'
    appicon.mkdir(parents=True,exist_ok=True)
    images=[]
    for point in [16,32,128,256,512]:
        for scale in [1,2]:
            name=f'icon_{point}x{point}' + ('@2x' if scale==2 else '') + '.png'
            shutil.copyfile(ROOT / 'Assets/AppIcon.iconset' / name,appicon / name)
            images.append({'idiom':'mac','size':f'{point}x{point}','scale':f'{scale}x','filename':name})
    (appicon/'Contents.json').write_text(json.dumps({'images':images,'info':{'version':1,'author':'xcode'}}))
    (catalog/'Contents.json').write_text(json.dumps({'info':{'version':1,'author':'xcode'}}))

def register_app(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    run(['ditto', '--norsrc', source, destination])
    run(['xattr', '-cr', destination])
    run(['codesign', '--verify', '--deep', '--strict', destination])
    lsregister = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
    # Leave only the installed copy registered, so the gallery cannot select a temporary build.
    subprocess.run([lsregister, '-u', str(source)], check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(['pluginkit', '-r', str(source / 'Contents/PlugIns' / (WIDGET_NAME + '.appex'))],
                   check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    run([lsregister, '-f', destination], stdout=subprocess.DEVNULL)
    run(['pluginkit', '-a', destination / 'Contents/PlugIns' / (WIDGET_NAME + '.appex')])


def has_xcodebuild():
    if not shutil.which('xcodebuild'):
        return False
    probe = subprocess.run(['xcodebuild', '-version'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return probe.returncode == 0


def build_with_swiftc(build, version, build_number):
    release = build / 'Release'
    release.mkdir(parents=True, exist_ok=True)
    modcache = build / 'ModuleCache'
    modcache.mkdir(parents=True, exist_ok=True)
    sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
    app = release / (APP_NAME + '.app')
    contents = app / 'Contents'
    app_macos = contents / 'MacOS'
    app_res = contents / 'Resources'
    app_plugins = contents / 'PlugIns'
    app_macos.mkdir(parents=True, exist_ok=True)
    app_res.mkdir(parents=True, exist_ok=True)
    app_plugins.mkdir(parents=True, exist_ok=True)

    appex = build / (WIDGET_NAME + '.appex')
    w_contents = appex / 'Contents'
    w_macos = w_contents / 'MacOS'
    w_res = w_contents / 'Resources'
    w_macos.mkdir(parents=True, exist_ok=True)
    w_res.mkdir(parents=True, exist_ok=True)

    widget_files = [str(ROOT / 'Sources' / n) for n in ['SolarTerms.swift', 'Model.swift', 'SharedState.swift', 'CalendarCard.swift', 'Widget.swift']]
    widget_slices = []
    for arch in ('arm64', 'x86_64'):
        out = build / f'widget-{arch}'
        run([
            'xcrun', 'swiftc', '-module-cache-path', modcache, '-swift-version', '5',
            '-parse-as-library', '-application-extension', '-D', 'WIDGET_EXTENSION', '-O',
            '-module-name', WIDGET_NAME, '-target', f'{arch}-apple-macos14.0', '-sdk', sdk,
            *widget_files, '-o', out,
        ])
        widget_slices.append(out)
    widget_bin = w_macos / WIDGET_NAME
    run(['lipo', '-create', *widget_slices, '-output', widget_bin])
    widget_bin.chmod(0o755)

    widget_info = plistlib.loads((ROOT / 'widget-Info.plist').read_bytes())
    widget_info.update({
        'CFBundleExecutable': WIDGET_NAME,
        'CFBundleIdentifier': BUNDLE_ID + '.Widget',
        'CFBundleName': WIDGET_NAME,
        'CFBundleShortVersionString': version,
        'CFBundleSupportedPlatforms': ['MacOSX'],
        'CFBundleVersion': build_number,
    })
    (w_contents / 'Info.plist').write_bytes(plistlib.dumps(widget_info))
    meta_src = ROOT / 'Assets/Metadata.appintents'
    if meta_src.is_dir():
        run(['ditto', '--norsrc', meta_src, w_res / 'Metadata.appintents'])
    run(['xattr', '-cr', appex])
    run(['codesign', '--force', '--sign', '-', '--entitlements', ROOT / 'widget.entitlements', appex])
    run(['codesign', '--verify', '--deep', '--strict', appex])

    app_sources = ['ToolboxBridge.swift', 'CardUpdateMenu.swift', 'AppSettings.swift', 'CalendarSettings.swift', 'AppUpdater.swift', 'StatusPopover.swift', 'WidgetSelfRepair.swift', 'MenuCustomization.swift', 'SolarTerms.swift', 'Model.swift', 'SharedState.swift', 'CalendarSyncModel.swift', 'CalendarSyncFiles.swift', 'CalendarCloudSync.swift', 'CalendarCard.swift', 'CalendarWeather.swift', 'MetWeather.swift', 'CalendarWeatherLocation.swift', 'CalendarWeatherTrend.swift', 'CalendarDesktopCard.swift', 'WeatherAtmosphere.swift', 'LiveDesktopCard.swift', 'Host.swift', 'AppFeatures.swift']
    app_files = [str(kit.source(ROOT, n)) for n in app_sources]
    sparkle_flags = updater_build.compile_flags(ROOT)
    app_slices = []
    for arch in ('arm64', 'x86_64'):
        out = build / f'app-{arch}'
        run([
            'xcrun', 'swiftc', '-module-cache-path', modcache, '-swift-version', '5',
            '-O', '-module-name', APP_TARGET, '-target', f'{arch}-apple-macos14.0', '-sdk', sdk,
            *sparkle_flags, *kit.flags(arch), *app_files, '-o', out,
        ])
        app_slices.append(out)
    app_bin = app_macos / APP_NAME
    run(['lipo', '-create', *app_slices, '-output', app_bin])
    app_bin.chmod(0o755)

    (contents / 'PkgInfo').write_bytes(b'APPL????')
    app_info = plistlib.loads((ROOT / 'app-Info.plist').read_bytes())
    app_info.update({
        'CFBundleExecutable': APP_NAME,
        'CFBundleIdentifier': BUNDLE_ID,
        'CFBundleName': APP_NAME,
        'CFBundleShortVersionString': version,
        'CFBundleSupportedPlatforms': ['MacOSX'],
        'CFBundleVersion': build_number,
    })
    (contents / 'Info.plist').write_bytes(plistlib.dumps(app_info))
    (app_res / 'AppIcon.icns').write_bytes((ROOT / 'Assets/AppIcon.icns').read_bytes())
    (app_res / 'THIRD-PARTY-NOTICES.txt').write_bytes((ROOT / 'THIRD-PARTY-NOTICES.txt').read_bytes())
    for res_dir in ('WeatherIcons', 'WeatherTextures'):
        src_dir = ROOT / 'Resources' / res_dir
        if src_dir.is_dir():
            run(['ditto', '--norsrc', src_dir, app_res / res_dir])
    run(['ditto', '--norsrc', appex, app_plugins / (WIDGET_NAME + '.appex')])
    run(['xattr', '-cr', app])
    run(['codesign', '--force', '--sign', '-', '--entitlements', ROOT / 'app.entitlements', app])
    return app


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--install', action='store_true', help='Copy and register the new app in ~/Applications')
    parser.add_argument('--generate-only', action='store_true', help='Generate project, plists and icon without building')
    arguments = parser.parse_args()
    generate_project()
    generate_icon()
    if arguments.generate_only:
        print('Generated:', PROJECT)
        return

    build = pathlib.Path(tempfile.mkdtemp(prefix='lunarcalendar-build-'))
    if has_xcodebuild():
        run(['xcodebuild', '-project', PROJECT, '-target', APP_TARGET, '-configuration', 'Release',
             'SYMROOT=' + str(build), 'CODE_SIGN_IDENTITY=-', '-quiet'], cwd=ROOT)
        source = build / 'Release' / (APP_NAME + '.app')
    else:
        app_plist = plistlib.loads((ROOT / 'app-Info.plist').read_bytes())
        source = build_with_swiftc(build, app_plist['CFBundleShortVersionString'], app_plist['CFBundleVersion'])
    updater_build.finish(ROOT, source)
    run(['codesign', '--verify', '--deep', '--strict', source])
    output = source
    if arguments.install:
        output = pathlib.Path.home() / 'Applications' / (APP_NAME + '.app')
        register_app(source, output)
    delivery = ROOT / '交付'
    delivery.mkdir(exist_ok=True)
    archive = delivery / '万年历-Mac.zip'
    run(['ditto', '-c', '-k', '--norsrc', '--keepParent', output, archive])
    checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
    (delivery / 'SHA256SUMS').write_text(checksum + '  ' + archive.name + '\n', encoding='utf-8')
    record = {'app': str(output), 'build_app': str(source), 'archive': str(archive), 'sha256': checksum,
              'installed': arguments.install, 'bundle_id': BUNDLE_ID, 'widget_bundle_id': BUNDLE_ID + '.Widget'}
    (delivery / 'build-result.json').write_text(json.dumps(record, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(record, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
