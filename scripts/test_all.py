#!/usr/bin/env python3
"""Run source tests only. No installation or production server writes."""
from pathlib import Path
import concurrent.futures,importlib.util,os,subprocess,tempfile
ROOT=Path(__file__).resolve().parents[1]
def test_env():
    env=os.environ.copy()
    modcache=Path(tempfile.gettempdir())/'clang-modcache'
    modcache.mkdir(parents=True,exist_ok=True)
    env['CLANG_MODULE_CACHE_PATH']=str(modcache)
    env.setdefault('TMPDIR',tempfile.gettempdir())
    return env,str(modcache)
def run(slug):
    p=ROOT/'projects'/slug
    env,modcache=test_env()
    with tempfile.TemporaryDirectory(prefix='desktop-kit-test-') as tmp:
        if slug in ['api-usage','home-overview']:
            command = ['python3', 'test.py' if slug=='api-usage' else 'Tests/run.py']
            r = subprocess.run(command, cwd=p, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            return slug, r.returncode==0, r.stdout
        commands={
            'mac-vitals':[['bash','Tests/run-duck-tests.sh'],['xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','Sources/Metrics.swift','Tests/CoreTests.swift','-o',str(Path(tmp)/'core')],[str(Path(tmp)/'core')]],
            'codex-resets':[
                ['bash','Tests/run-tests.sh']],
            'vpn-card':[['bash','Tests/run-tests.sh'],['bash','Tests/run-shadowrocket-tests.sh'],['bash','Tests/run-site-tests.sh'],['bash','Tests/run-traffic-tests.sh'],['bash','Tests/run-node-tests.sh'],['bash','Tests/run-shadowrocket-node-tests.sh'],['bash','Tests/run-node-picker-tests.sh']],
            'nikki-card':[['python3','Tests/run.py'],['bash','Tests/run-traffic-tests.sh'],['bash','Tests/run-preview-tests.sh']],
            'lunar-calendar':[['xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','Sources/Model.swift','Sources/SolarTerms.swift','Sources/SharedState.swift','Tests/ModelTests.swift','-o',str(Path(tmp)/'tests')],[str(Path(tmp)/'tests')]],
            'desktop-toolbox':[],
        }[slug]
        if slug in ['nikki-card','vpn-card']:
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','Sources/MenuBarDisplay.swift','Tests/MenuBarTests.swift','-o',str(Path(tmp)/'menu-tests')],[str(Path(tmp)/'menu-tests')]]
        if slug != 'desktop-toolbox':
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-swift-version','5','-parse-as-library','Sources/AppSettings.swift','Sources/MenuCustomization.swift','Tests/MenuCustomizationTests.swift','-o',str(Path(tmp)/'custom-menu-tests')],[str(Path(tmp)/'custom-menu-tests')]]
        additional={
            'mac-vitals':[('temperature-face',['Sources/Metrics.swift','Tests/TemperatureFaceTests.swift']),('curve',['Sources/Metrics.swift','Sources/Card.swift','Tests/CurveTests.swift'])],
            'codex-resets':[
                ('original-post',['Sources/Model.swift','Tests/OriginalPostTests.swift']),
                ('reaction',['Sources/ReactionModel.swift','Tests/ReactionTests.swift']),
                ('reaction-transport',['Sources/Model.swift','Sources/ReactionModel.swift','Sources/LiveReactions.swift','Tests/ReactionTransportTests.swift']),
            ],
            'lunar-calendar':[
                ('birthday',['Sources/Model.swift','Sources/SolarTerms.swift','Sources/SharedState.swift','Tests/BirthdayReminderTests.swift']),
                ('sync',['Sources/Model.swift','Sources/SolarTerms.swift','Sources/SharedState.swift','Sources/CalendarSyncModel.swift','Sources/CalendarSyncFiles.swift','Tests/SyncTests.swift']),
                ('weather',['Sources/CalendarWeather.swift','Sources/CalendarWeatherLocation.swift','Sources/CalendarWeatherTrend.swift','Sources/MetWeather.swift','Tests/WeatherTests.swift']),
                ('met-weather',['Sources/CalendarWeather.swift','Sources/CalendarWeatherLocation.swift','Sources/CalendarWeatherTrend.swift','Sources/MetWeather.swift','Tests/MetWeatherTests.swift']),
            ],
            'desktop-toolbox':[
                ('grid',[str(ROOT/'shared/ToolboxKit/Sources/ToolboxKit/Layout.swift'),'Tests/GridTests.swift']),
                ('selection',['Sources/ToolboxSelection.swift','Tests/SelectionTests.swift']),
            ],
        }.get(slug,[])
        for name,sources in additional:
            executable=str(Path(tmp)/name)
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-swift-version','5','-parse-as-library',*(['-D','UNIFIED_DESK'] if name=='reaction-transport' else []),*sources,'-o',executable],[executable]]
        if slug=='desktop-toolbox':
            spec=importlib.util.spec_from_file_location('tb_updater',p/'updater_build.py')
            mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
            flags=mod.compile_flags(p)+['-Xlinker','-rpath','-Xlinker',str(mod.prepare(p))]
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-swift-version','5','-parse-as-library',*flags,str(ROOT/'shared/ToolboxKit/Adapters/AppUpdater.swift'),'Sources/SuiteUpdates.swift','Tests/UpdateTests.swift','-o',str(Path(tmp)/'updates')],[str(Path(tmp)/'updates')],['python3','Tests/run_bridge.py']]
        if slug=='vpn-card':
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','Sources/Model.swift','Sources/Backend.swift','Tests/ProviderNodeTests.swift','-o',str(Path(tmp)/'provider-tests')],[str(Path(tmp)/'provider-tests')]]
        if slug=='nikki-card':
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','Sources/SubscriptionRefresh.swift','Tests/SubscriptionRefreshTests.swift','-o',str(Path(tmp)/'subscription-tests')],[str(Path(tmp)/'subscription-tests')]]
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-parse-as-library','Sources/Model.swift','Sources/WidgetData.swift','Tests/WidgetTests.swift','-o',str(Path(tmp)/'widget-tests')],[str(Path(tmp)/'widget-tests')]]
        if (ROOT/'shared/ToolboxKit/Adapters/WidgetSelfRepair.swift').exists() and (p/'Tests/RepairTests.swift').exists():
            commands += [['xcrun','swiftc','-module-cache-path',modcache,'-swift-version','5','-parse-as-library',str(ROOT/'shared/ToolboxKit/Adapters/WidgetSelfRepair.swift'),'Tests/RepairTests.swift','-o',str(Path(tmp)/'repair')],[str(Path(tmp)/'repair')]]
        logs=[]
        for command in commands:
            r=subprocess.run(command,cwd=p,env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            logs.append(r.stdout)
            if r.returncode:return slug,False,'\n'.join(logs)
        return slug,True,'\n'.join(logs)
def main():
    env,_=test_env()
    subprocess.run(['python3','-B','scripts/sync_toolbox.py','--check'], cwd=ROOT, env=env, check=True)
    subprocess.run(['python3','-B','scripts/test_release_preflight.py'], cwd=ROOT, env=env, check=True)
    settings=subprocess.run(['bash','shared/settings/Tests/run-settings-tests.sh'],cwd=ROOT,env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    with tempfile.TemporaryDirectory(prefix='kit-tests-') as scratch:
        kit = subprocess.run(['xcrun','swift','test','--package-path',str(ROOT/'shared/ToolboxKit'),
                              '--scratch-path',scratch],cwd=ROOT,env=env)
    failed=settings.returncode != 0 or kit.returncode != 0
    print(('FAIL ' if failed else 'PASS ')+'shared-settings',flush=True);print(settings.stdout,flush=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        for slug,ok,log in pool.map(run,['codex-resets','vpn-card','lunar-calendar','nikki-card','mac-vitals','desktop-toolbox','api-usage','home-overview']):
            print(('PASS ' if ok else 'FAIL ')+slug,flush=True);print(log,flush=True);failed |= not ok
    raise SystemExit(1 if failed else 0)
if __name__=='__main__':main()
