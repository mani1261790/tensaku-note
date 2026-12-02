#!/usr/bin/env python3
"""Set public update settings before building. Never accepts private keys."""
import argparse, base64, plistlib
from pathlib import Path
from urllib.parse import urlparse
p = argparse.ArgumentParser()
p.add_argument('--feed', required=True)
p.add_argument('--public-key', required=True)
a = p.parse_args()
url = urlparse(a.feed)
if url.scheme != 'https' or not url.hostname or url.username or url.password:
    p.error('Feed must be a public HTTPS URL without credentials')
try:
    assert len(base64.b64decode(a.public_key, validate=True)) == 32
except Exception:
    p.error('Expected a 32-byte base64 Ed25519 public key')
path = Path(__file__).resolve().parents[1] / 'Native/Info.plist'
data = plistlib.loads(path.read_bytes())
data.update(SUFeedURL=a.feed, SUPublicEDKey=a.public_key, SUEnableAutomaticChecks=True)
path.write_bytes(plistlib.dumps(data, sort_keys=False))
print('Public update settings saved. Rebuild and sign the app.')
