"""Check the actual pub dry-run tree before allowing a release."""
from pathlib import Path
import re
import subprocess
import sys

allowed = {
    "SECURITY.md", "CHANGELOG.md", "LICENSE", "README.md", "THIRD_PARTY_NOTICES.md",
    "pubspec.yaml", "example/example.dart", "hook/build.dart",
}
tracked = subprocess.check_output(
    ["git", "ls-files", "lib"], text=True
).splitlines()
allowed.update(path for path in tracked if path.endswith(".dart"))
preview = Path(sys.argv[1]).read_text(encoding="utf-8")
parents = []
files = set()
for line in preview.splitlines():
    match = re.fullmatch(r"((?:│   |    )*)[├└]── (.+)", line)
    if not match:
        continue
    depth = len(match[1]) // 4
    parents = parents[:depth]
    name = match[2].split(" (", 1)[0]
    if not re.fullmatch(r"[\w.-]+", name) or name in {".", ".."}:
        sys.exit("Unexpected package entry")
    parents.append(name)
    path = "/".join(parents)
    if path in allowed:
        files.add(path)
    elif not any(f.startswith(path + "/") for f in allowed):
        sys.exit("Unapproved file in package preview")
if files != allowed:
    sys.exit("Incomplete package manifest or unsupported pub output")
print(f"Verified {len(files)} public package files")
