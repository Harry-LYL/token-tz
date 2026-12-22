"""Package allowlisted, staged application files and verify the ZIP by reread."""
from pathlib import Path
import hashlib, sys, zipfile, struct

source, output = map(Path, sys.argv[1:])
root = source.name
files = [p for p in source.rglob('*') if p.is_file()]
required = {'TZSync.exe','00-先读我.html','00-AGENTS-先读交接.md','tz-test.html',
            'resources/app/usage/ccusage.exe','resources/app/main.cjs',
            'resources/app/node_modules/koffi/src/koffi/src/static.cjs',
            'resources/app/node_modules/@koromix/koffi-win32-x64/win32_x64/koffi.node'}
names = {p.relative_to(source).as_posix() for p in files}
assert not required - names, required - names
for f in files:
    assert not f.name.startswith('.') and f.name.lower() not in {
        'data.js','settings.json','usage.json','original.json','zone-history.json','profiles.yaml','default_app.asar'}
    assert not f.is_symlink()
    if f.suffix in ('.exe','.node'):
        with f.open('rb') as h:
            assert h.read(2)==b'MZ'
            h.seek(60)
            h.seek(struct.unpack('<I', h.read(4))[0])
            assert h.read(6) == b'PE\x00\x00\x64\x86'
    if 'resources/app' in f.as_posix() and f.suffix in ('.json','.html','.md','.cjs','.js','.css'):
        content=f.read_bytes()
        for s in [b'/Users/',b'127.0.0.1:9097',b'RioLU',b'clash-verge.yaml',b'sk-proj-',b'BEGIN PRIVATE KEY',b'Bearer ',b'203.0.113.18']:
            assert s not in content, (f,s)
output.mkdir(parents=True,exist_ok=True)
zname=output/(root+'.zip')
with zipfile.ZipFile(zname, 'x', compression=zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    for name in sorted(names):
        z.write(source/name,root+'/'+name)
with zipfile.ZipFile(zname) as z:
    assert z.testzip() is None
    assert len(z.namelist())==len(names)
    assert {n.split('/',1)[1] for n in z.namelist()}==names
    for f in required:
        assert z.read(root+'/'+f)==(source/f).read_bytes()
digest=hashlib.sha256(zname.read_bytes()).hexdigest()
zname.with_suffix('.zip.sha256').write_text(digest+'  '+zname.name+'\n')
print('PASS ZIP',zname,len(names),zname.stat().st_size,digest)

