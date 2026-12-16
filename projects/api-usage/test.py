from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parent
with tempfile.TemporaryDirectory(prefix='api-card-tests-') as d:
    exe=Path(d)/'tests'
    subprocess.run(['xcrun','swiftc','-parse-as-library',str(r/'Sources/Core.swift'),str(r/'Sources/SiliconReading.swift'),str(r/'Tests/CoreTests.swift'),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
with tempfile.TemporaryDirectory(prefix='api-toolbox-tests-') as d:
    stage=Path(d)
    shared=(r/'Sources/ToolboxShared.swift').read_text().replace('FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HomeAtlasToolbox")','URL(fileURLWithPath:"'+str(stage/'state')+'")')
    bridge=(r/'Sources/ToolboxBridge.swift').read_text().replace('let d = UserDefaults.standard','let d = UserDefaults(suiteName: "APIUsageIsolatedTests")!')
    startup=(r/'Sources/SuiteStartupBridge.swift').read_text().replace('FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HomeAtlasToolbox/startup")','URL(fileURLWithPath:"'+str(stage/'startup')+'")')
    tests=(r/'Tests/BridgeTests.swift').read_text().replace('let d = UserDefaults.standard','let d = UserDefaults(suiteName: "APIUsageIsolatedTests")!')
    for name,content in [('Shared.swift',shared),('Bridge.swift',bridge),('Startup.swift',startup),('Tests.swift',tests)]: (stage/name).write_text(content)
    subprocess.run(['xcrun','swiftc','-parse-as-library',*sorted(stage.glob('*.swift')),'-o',str(stage/'test')],check=True)
    subprocess.run([str(stage/'test')],check=True,timeout=20)

with tempfile.TemporaryDirectory(prefix='silicon-cache-tests-') as d:
    exe=Path(d)/'tests'
    subprocess.run(['xcrun','swiftc','-parse-as-library',str(r/'Sources/Core.swift'),str(r/'Sources/SiliconReading.swift'),str(r/'Tests/SiliconTests.swift'),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

with tempfile.TemporaryDirectory(prefix='api-billing-period-tests-') as d:
    exe=Path(d)/'tests'
    subprocess.run(['xcrun','swiftc','-parse-as-library',str(r/'Sources/Core.swift'),str(r/'Sources/SiliconReading.swift'),str(r/'Tests/BillingPeriodTests.swift'),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

# Explicit test sources. Every HTTP test uses a stub session. Store tests use
# a temporary data folder and never start an application or read the keychain.
for suite, sources in [
    ("GeminiBalance", ["GeminiBalance"]),
    ("GoogleOAuth", ["GoogleOAuth"]),
    ("GoogleMonitoring", ["GoogleMonitoring"]),
    ("GoogleServiceAccount", ["GoogleOAuth","GoogleServiceAccount"]),
    ("GeminiIntegration", ["GeminiBalance", "GoogleOAuth", "GoogleMonitoring",
                            "GoogleServiceAccount", "GeminiEstimate", "GeminiStore", "Store", "UsageWindow", "SiliconWebLogin"]),
]:
    with tempfile.TemporaryDirectory(prefix='api-gemini-tests-') as d:
        exe = Path(d) / 'tests'
        files = [r/'Sources'/(name+'.swift') for name in ['Core', 'SiliconReading', *sources]]
        subprocess.run(['xcrun','swiftc','-parse-as-library', *files,
                        r/'Tests'/(suite+'Tests.swift'), '-o',exe], check=True)
        subprocess.run([exe], check=True, timeout=30)
