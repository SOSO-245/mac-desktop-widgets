from pathlib import Path
import sys
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root.parents[1] / "shared/ToolboxKit"))
import bridge_tests
bridge_tests.run(root)
