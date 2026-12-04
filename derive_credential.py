"""Derive Shinchoku's Basic Auth credential without passing a password in argv."""

import base64
import hashlib
import hmac
import json
from pathlib import Path
import sys


def main():
    path, salt_text, url, username = sys.argv[1:]
    salt = base64.b64decode(salt_text, validate=True)
    if len(salt) != 16:
        return 1
    settings = json.loads(Path(path).read_text(encoding="utf-8"))
    if settings["url"].strip().rstrip("/") != url or settings["username"].strip() != username:
        return 1
    root = hashlib.pbkdf2_hmac("sha256", settings["password"].encode(), salt, 600_000, dklen=32)
    print("sk1." + hmac.digest(root, b"shinchoku-sign-in-v1", "sha256").hex())
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, KeyError, TypeError, ValueError):
        sys.exit(1)
