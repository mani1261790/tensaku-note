"""Exercise local packaging without touching a real release or signing identity."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

repo = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='Tensaku test ', suffix='.noindex') as tmp:
    work = Path(tmp)
    for directory in ('scripts', 'Native/Sources', 'Native/Resources', 'Native/TensakuNote.xcodeproj/xcshareddata'):
        shutil.copytree(repo / directory, work / directory)
    for name in ('create_project.py', 'Info.plist', 'Info-iPad.plist', 'TensakuNoteMac.entitlements'):
        shutil.copy2(repo / 'Native' / name, work / 'Native')
    (work / 'Native/Vendor').symlink_to(repo / 'Native/Vendor', target_is_directory=True)
    package = work / 'output/TensakuNote.zip'

    def build(identity, *args):
        result = subprocess.run(['scripts/build-mac.sh', *args], cwd=work, text=True,
                                env=dict(os.environ, TENSAKU_SIGN_IDENTITY=identity),
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        assert not list((work / 'output').glob('.release.*'))
        assert not list(work.rglob('TensakuNote.app'))
        assert not list(work.rglob('添削ノート.app'))
        return result

    check = build('', '--check')
    assert check.returncode == 0, check.stdout[-2000:]
    assert not package.exists()
    for _ in range(2):
        result = build('-')
        assert result.returncode == 0, result.stdout[-2000:]
        with zipfile.ZipFile(package) as archive:
            assert archive.testzip() is None
        with tempfile.TemporaryDirectory(dir=work) as unpack:
            subprocess.run(['ditto', '-x', '-k', package, unpack], check=True)
            app = Path(unpack) / '添削ノート.app'
            assert (app / 'Contents/MacOS/TensakuNote').is_file()
            subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    before = package.read_bytes()
    failed = build('TensakuNote-Nonexistent-Identity')
    assert failed.returncode != 0 and 'TensakuNote-Nonexistent-Identity' in failed.stdout
    assert package.read_bytes() == before
    assert list(package.parent.iterdir()) == [package]
    print('PASS: Debug check, two builds, failed re-sign, one intact ZIP and no loose application bundles')
