import hashlib
import os
from pathlib import Path
import re
import urllib.parse
import urllib.request
import zipfile

url=os.environ['AIRSIM_DIAGNOSTIC_ASSET_URL']
expected=os.environ['AIRSIM_DIAGNOSTIC_SHA256']
assert urllib.parse.urlsplit(url).scheme=='https'
assert urllib.parse.urlsplit(url).hostname=='release-assets.githubusercontent.com'
assert re.fullmatch('[0-9a-f]{64}',expected)
output=Path('build/inspection-input');output.mkdir(parents=True)
archive=output/'result.zip'
with urllib.request.urlopen(url,timeout=60) as source, archive.open('wb') as target:
    while block:=source.read(1024*1024):target.write(block)
assert hashlib.sha256(archive.read_bytes()).hexdigest()==expected
with zipfile.ZipFile(archive) as package:
    for item in package.infolist():
        assert (output/item.filename).resolve().is_relative_to(output.resolve())
    package.extractall(output)
assert (output/'build/ThemeSmoke.xcresult').is_dir()
print('Verified native diagnostic archive digest and extracted result bundle')
