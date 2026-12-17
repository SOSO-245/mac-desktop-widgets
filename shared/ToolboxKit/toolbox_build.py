"""Build the local static SwiftPM product. App-only adapters stay outside widgets."""
import fcntl
import functools
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

PACKAGE = Path(__file__).resolve().parent
ADAPTERS = PACKAGE / 'Adapters'

@functools.lru_cache(None)
def product(arch):
    if arch not in ('arm64', 'x86_64'):
        raise ValueError(arch)
    key = hashlib.sha256(os.fsencode(PACKAGE)).hexdigest()[:16]
    scratch = Path(tempfile.gettempdir()) / ('toolbox-kit-' + key) / arch
    command = ['xcrun','swift','build','--package-path',str(PACKAGE),'--scratch-path',str(scratch),
               '--triple',arch+'-apple-macosx14.0','--configuration','release','--product','ToolboxKit',
               '-Xswiftc','-gnone','-Xswiftc','-debug-prefix-map','-Xswiftc',str(PACKAGE)+'=ToolboxKit']
    # The release builder starts several app builds at once. Serialize only the same slice.
    scratch.mkdir(parents=True, exist_ok=True)
    with (scratch/'kit-build.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        subprocess.run(command, check=True)
        directory = Path(subprocess.check_output(command + ['--show-bin-path'], text=True).strip())
    # Legacy SwiftPM puts modules in Modules/, Swift Build puts them next to the archive.
    if not (directory/'libToolboxKit.a').exists() and (scratch/'out/Products/Release/libToolboxKit.a').exists():
        directory = scratch/'out/Products/Release'
    if not (directory/'libToolboxKit.a').is_file() or not (modules(directory)/'ToolboxKit.swiftmodule').exists():
        raise RuntimeError('ToolboxKit product incomplete')
    return directory

def modules(directory):
    return directory/'Modules' if (directory/'Modules/ToolboxKit.swiftmodule').exists() else directory

def flags(arch):
    directory = product(arch)
    return ['-I',str(modules(directory)),str(directory/'libToolboxKit.a'), '-Xlinker', '-S']

def xcode(settings, quote, archs):
    for arch in archs:
        directory = product(arch)
        for name, path in [('SWIFT_INCLUDE_PATHS',modules(directory)),('LIBRARY_SEARCH_PATHS',directory)]:
            settings[quote(f'{name}[arch={arch}]')] = quote('$(inherited) "'+str(path)+'"')
    settings['OTHER_LDFLAGS'] = quote('$(inherited) -framework Sparkle -lToolboxKit -Wl,-S')

def source(root, name):
    adapter = ADAPTERS / name
    return adapter if adapter.is_file() else root/'Sources'/name

def project_path(root, name):
    return os.path.relpath(source(root, name), root)

def sources(root, *, desktop=False, repair=False, api=False):
    result = sorted((root/'Sources').glob('*.swift')) + [ADAPTERS/'AppUpdater.swift']
    if desktop:
        result.extend([ADAPTERS/'ToolboxBridge.swift', ADAPTERS/'CardUpdateMenu.swift'])
    if api:
        result.append(ADAPTERS/'APIUsageBridge.swift')
    if repair:
        result.append(ADAPTERS/'WidgetSelfRepair.swift')
    return result
