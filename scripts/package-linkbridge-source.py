"""Package only reviewed files from the Connect distribution manifest."""
# SPDX-License-Identifier: AGPL-3.0-only
from hashlib import sha256
from pathlib import Path, PurePosixPath
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import re

ROOT = Path(__file__).resolve().parents[1]
NAME = 'LinkBridge-Connect-2.1.5'
MANIFEST = 'SOURCE-MANIFEST.sha256'


def package():
    folder = ROOT / 'dist' / 'windows'
    folder.mkdir(parents=True, exist_ok=True)
    archive = folder / (NAME + '-source.zip')
    manifest = (ROOT / MANIFEST).read_bytes()
    files = {MANIFEST: sha256(manifest).hexdigest()}
    seen = {MANIFEST.lower()}
    for line in manifest.decode('utf-8').splitlines():
        digest, name = line.split('  ', 1)
        path = PurePosixPath(name)
        if (not re.fullmatch('[0-9a-f]{64}', digest) or name.lower() in seen
                or '\\' in name or ':' in name or path.is_absolute()
                or path.as_posix() != name
                or set(path.parts).intersection({'..', '.git', 'node_modules', 'dist', 'target'})
                or (ROOT / path).resolve() != ROOT / path):
            raise ValueError(f'Invalid manifest entry {name}')
        seen.add(name.lower())
        files[name] = digest
    required = ['scripts/linkbridge-update-manifest.py',
                'apps/codex-plus-manager/src-tauri/src/linkbridge_update.rs',
                'apps/codex-plus-manager/src-tauri/src/linkbridge_update/public-key.txt',
                'apps/codex-plus-manager/src-tauri/src/linkbridge_update/release.rs',
                'apps/codex-plus-manager/src-tauri/src/linkbridge_update/windows.rs',
                'apps/codex-plus-manager/src-tauri/src/linkbridge_update/macos.rs',
                'apps/codex-plus-manager/src-tauri/src/linkbridge_update/macos/Update.swift',
                'LICENSE', 'LINKBRIDGE.md', 'Cargo.lock', 'DEPENDENCY-NOTICES.txt',
                'scripts/build-linkbridge.ps1', 'scripts/build-linkbridge-macos.sh',
                'apps/linkbridge-import/macos/Application.swift', 'apps/linkbridge-import/macos/Import.swift',
                'scripts/build-linkbridge-setup.ps1', 'scripts/installer/windows/LinkBridgeConnect.nsi',
                'scripts/test-linkbridge-setup.ps1', 'apps/linkbridge-import/ImportInstance.cs',
                'apps/linkbridge-import/tests/RunWindowSessionTests.ps1', 'apps/linkbridge-import/tests/WindowSessionTests.cs',
                'apps/linkbridge-import/macos/Storage.swift', 'apps/linkbridge-import/macos/build.sh',
                'apps/linkbridge-import/macos/test.sh', 'apps/linkbridge-import/Program.cs',
                'apps/codex-plus-manager/src-tauri/src/linkbridge.rs']
    if not all(item in files for item in required):
        raise ValueError('Incomplete source manifest')
    tmp = archive.with_suffix('.zip.part')
    with ZipFile(tmp, 'w', compression=ZIP_DEFLATED) as output:
        for name, digest in sorted(files.items()):
            data = (ROOT / name).read_bytes()
            if sha256(data).hexdigest() != digest:
                raise ValueError(f'Source checksum mismatch {name}')
            info = ZipInfo(NAME + '/' + name, date_time=(2026, 12, 17, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o100755 if name.endswith('.sh') else 0o100644) << 16
            output.writestr(info, data, compress_type=ZIP_DEFLATED, compresslevel=6)
    with ZipFile(tmp) as check:
        if len(check.namelist()) != len(files) or check.testzip() is not None:
            raise ValueError('Source archive verification failed')
    digest = sha256(tmp.read_bytes()).hexdigest()
    tmp.replace(archive)
    record = f'{digest}  {archive.name}\n'
    archive.with_suffix('.zip.sha256').write_text(record, encoding='ascii', newline='\n')
    print(len(files), 'files', archive.stat().st_size, 'bytes', record.strip())


if __name__ == '__main__':
    package()
