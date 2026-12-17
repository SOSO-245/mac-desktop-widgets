#!/usr/bin/env python3
"""Validate package consumers without copying code over their app-specific sources."""
import argparse
import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECTS = {
    'desktop-toolbox':'桌面工具箱', 'api-usage':'API用量卡片', 'home-overview':'Mac家庭概览',
    'codex-resets':'Codex重置小组件', 'lunar-calendar':'Mac万年历', 'mac-vitals':'Mac实时监测',
    'nikki-card':'Nikki实时小组件', 'vpn-card':'FlClash实时小组件',
}
LEGACY = ('ToolboxShared', 'ToolboxBridge', 'AppUpdater', 'SuiteStartupBridge', 'WidgetSelfRepair')

def digest(root):
    kit = root / 'shared/ToolboxKit'
    required = ['Package.swift', 'toolbox_build.py', 'bridge_tests.py', 'Sources/ToolboxKit/Layout.swift',
                'Sources/ToolboxKit/Presence.swift', 'Sources/ToolboxKit/Startup.swift',
                'Sources/ToolboxKit/CardVisibility.swift', 'Adapters/APIUsageBridge.swift',
                'Adapters/ToolboxBridge.swift','Adapters/CardUpdateMenu.swift',
                'Adapters/AppUpdater.swift', 'Adapters/WidgetSelfRepair.swift']
    for name in required:
        if not (kit/name).is_file():
            raise SystemExit(f'Missing package component {name}')
    return {str(f.relative_to(kit)): hashlib.sha256(f.read_bytes()).digest()
            for pattern in ('*.swift','*.py','Sources/**/*.swift','Adapters/*.swift','Tests/**/*.swift')
            for f in kit.glob(pattern)}

def check(folder):
    for name in LEGACY:
        if (folder/'Sources'/(name+'.swift')).exists():
            raise SystemExit(f'{folder.name} contains a stale {name}.swift')
    build = (folder/'build.py').read_text()
    if 'import toolbox_build as kit' not in build or 'ToolboxProtocolVersion' not in build:
        raise SystemExit(f'{folder.name} is missing the package or protocol version')

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Read-only, also the default')
    parser.add_argument('--local-workspace', type=Path)
    args = parser.parse_args()
    for slug in PROJECTS:
        check(ROOT/'projects'/slug)
    public = digest(ROOT)
    if args.local_workspace:
        for folder in PROJECTS.values():
            check(args.local_workspace/folder)
        private = digest(args.local_workspace)
        drift = sorted(k for k in set(public) | set(private) if public.get(k) != private.get(k))
        if drift:
            raise SystemExit('ToolboxKit differs: ' + ', '.join(drift))
    print('ToolboxKit consumers verified. No files copied.')
