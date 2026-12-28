"""Build a CycloneDX inventory from the verified native release directory."""
from hashlib import sha256
import json
from pathlib import Path
import re
import sys


def inventory(directory, pin_file=Path("native/openssl.sha256")):
    digest, archive = pin_file.read_text().split()
    version = re.fullmatch(r"openssl-(3\.5\.\d+)\.tar\.gz", archive)[1]
    components = [{
        "type": "library", "name": "OpenSSL", "version": version,
        "bom-ref": "openssl", "purl": f"pkg:generic/openssl@{version}",
        "hashes": [{"alg": "SHA-256", "content": digest}],
    }]
    dependencies = []
    for file in sorted(directory.iterdir()):
        if file.suffix not in {".so", ".dylib", ".dll"}:
            continue
        data = file.read_bytes()
        if f"OpenSSL {version} ".encode() not in data:
            raise ValueError(f"Unexpected OpenSSL version in {file.name}")
        components.append({
            "type": "file", "name": file.name, "bom-ref": file.name,
            "hashes": [{"alg": "SHA-256", "content": sha256(data).hexdigest()}],
        })
        dependencies.append({"ref": file.name, "dependsOn": ["openssl"]})
    if len(dependencies) != 10:
        raise ValueError("Expected all ten native helpers")
    return {"bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
            "components": components, "dependencies": dependencies}


if __name__ == "__main__":
    directory = Path(sys.argv[1])
    result = inventory(directory)
    (directory / "native.cdx.json").write_text(
        json.dumps(result, indent=2) + "\n", encoding="utf-8")
