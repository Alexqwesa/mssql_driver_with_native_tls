"""Compare the pinned source with published OpenSSL LTS patches."""
import json
from pathlib import Path
import re
from urllib.request import urlopen

if __name__ == "__main__":
    pin = Path("native/openssl.sha256").read_text().split()[1]
    patch = int(re.fullmatch(r"openssl-3\.5\.(\d+)\.tar\.gz", pin)[1])
    url = "https://api.github.com/repos/openssl/openssl/releases?per_page=100"
    with urlopen(url, timeout=30) as response:
        versions = [int(m[1]) for release in json.load(response)
                    if not release["prerelease"] and not release["draft"]
                    if (m := re.fullmatch(r"openssl-3\.5\.(\d+)", release["tag_name"]))]
    if not versions or max(versions) > patch:
        raise SystemExit("Review the pinned OpenSSL 3.5 LTS version")
