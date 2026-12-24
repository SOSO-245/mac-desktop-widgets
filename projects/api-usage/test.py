from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parent
with tempfile.TemporaryDirectory(prefix='api-card-tests-') as d:
    exe=Path(d)/'tests'
    subprocess.run(['xcrun','swiftc','-parse-as-library',str(r/'Sources/Core.swift'),str(r/'Sources/SiliconReading.swift'),str(r/'Tests/CoreTests.swift'),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
import sys
root = r
sys.path.insert(0, str(root.parents[1] / "shared/ToolboxKit"))
import bridge_tests
bridge_tests.run(root, api=True)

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
    ("DisplayCurrency", []),
    ("GeminiBalance", ["GeminiBalance"]),
    ("GoogleOAuth", ["GoogleOAuth"]),
    ("GoogleMonitoring", ["GoogleMonitoring"]),
    ("UsageBars", ["GeminiBalance", "GoogleOAuth", "GoogleMonitoring",
                            "GoogleServiceAccount", "GeminiEstimate", "GeminiStore", "Store", "UsageWindow", "SiliconWebLogin", "UsageBars"]),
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
