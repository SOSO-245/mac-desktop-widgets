"""Isolate the shared state, IPC namespace and login-item bridge from real apps."""
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import uuid

KIT = Path(__file__).resolve().parent

def run(root, *, api=False):
    with tempfile.TemporaryDirectory(prefix="toolbox-test-") as temp:
        stage = Path(temp)
        env = dict(os.environ, TOOLBOX_TEST_ROOT=str(stage/'state'), TOOLBOX_TEST_NONCE=uuid.uuid4().hex)
        cmd = ['xcrun','swiftc','-swift-version','5','-D','TOOLBOX_TESTING','-parse-as-library']
        files = sorted((KIT/'Sources/ToolboxKit').glob('*.swift'))
        # The harness has a fake identifier, never a registered permanent application's ID.
        layout = stage/'Layout.swift'
        original = KIT/'Sources/ToolboxKit/Layout.swift'
        layout.write_text(original.read_text().replace('local.homeatlas.HomeEnergy','local.homeatlas.ToolboxTest'))
        files[files.index(original)] = layout
        lib = stage/'libToolboxKit.a'
        subprocess.run(cmd + ['-module-name','ToolboxKit','-emit-module','-emit-module-path',
                              stage/'ToolboxKit.swiftmodule','-emit-library','-static',*files,'-o',lib],check=True)
        if api:
            entry = stage/'APITest'
            src = KIT/'Adapters/APIUsageBridge.swift'
            test = root/'Tests/BridgeTests.swift'
            files = []
            for name in [src,test]:
                path = stage/name.name
                path.write_text(name.read_text().replace('let d = UserDefaults.standard',
                               'let d = UserDefaults(suiteName: "APIUsageIsolatedTests")!'))
                files.append(path)
        else:
            app = stage/'Harness.app'
            entry = app/'Contents/MacOS/Harness'
            entry.parent.mkdir(parents=True)
            (app/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier='local.homeatlas.ToolboxTest',
                CFBundleExecutable='Harness',CFBundlePackageType='APPL',LSUIElement=True)))
            files = [KIT/'Adapters/ToolboxBridge.swift',root/'Tests/BridgeHarness.swift']
        subprocess.run(cmd + ['-I',stage,*files,lib,'-o',entry],check=True)
        subprocess.run([entry],env=env,check=True,timeout=45)
