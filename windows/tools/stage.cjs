'use strict';
// node tools/stage.cjs <workspace with verified win32-x64 Electron and npm tools> <empty dest>
const fs=require('node:fs'),path=require('node:path'),hash=require('node:crypto');
const base=path.resolve(__dirname,'..');
const ws=path.resolve(process.argv[2]),dest=path.resolve(process.argv[3]);
const runtime=path.join(ws,'win32-x64');
const get=name=>require(require.resolve(name,{paths:[ws]}));
const PE=get('pe-library'),edit=get('resedit');
const cfg=require(path.join(base,'package.json'));
if (fs.readFileSync(path.join(runtime,'version'),'utf8').trim()!=='45.7.0') throw Error('runtime');
fs.mkdirSync(dest,{recursive:false,mode:0o755});
function put(source,target) {
  fs.mkdirSync(path.dirname(target),{recursive:true});
  fs.copyFileSync(source,target,fs.constants.COPYFILE_EXCL);
  fs.chmodSync(target,target.endsWith('.exe')?0o755:0o644);
}
for(const f of fs.readdirSync(runtime,{withFileTypes:true})) {
  if(f.isFile()&&!['electron.exe','version'].includes(f.name)&&!f.name.startsWith('.')) put(path.join(runtime,f.name),path.join(dest,f.name));
}
for(const lang of ['en-US','zh-CN','zh-TW']) {
  const name='locales/'+lang+'.pak';
  put(path.join(runtime,name),path.join(dest,name));
}
const app=path.join(dest,'resources/app');
function include(name) {put(path.join(base,name),path.join(app,name));}
['main.cjs','island.cjs','model.cjs','preload.cjs','package.json','engine/engine.cjs',
  'usage/ccusage.exe','usage/ccusage-LICENSE.txt',...['collector','report','harness','antigravity','common'].map(x=>'usage/'+x+'.cjs')].forEach(include);
for (const f of ['desktop','icons']) {
  for (const name of fs.readdirSync(path.join(base,f))) {
    if(name!=="echarts.min.js"&&!/^[a-z0-9_-]+\.(html|js|css|png|json|txt)$/i.test(name)||name.toLowerCase()==='data.js') throw Error('Unexpected file '+name);
    include(f+'/'+name);
  }
}
const native='@koromix/koffi-win32-x64/';
for(const name of ['koffi/LICENSE.txt','koffi/package.json','koffi/index.cjs','koffi/src/koffi/index.cjs','koffi/src/koffi/src/static.cjs',
      native+'index.js',native+'package.json',native+'win32_x64/koffi.node']) {
  put(path.join(ws,'node_modules',name),path.join(app,'node_modules',name));
}
// Create a multi-resolution icon without discarding alpha on the tiniest sizes.
const sizes=[16,24,32,48,64,128,256],table=Buffer.alloc(6+16*sizes.length);
table.writeUInt16LE(1,2); table.writeUInt16LE(sizes.length,4);
let at=table.length;
const blocks=sizes.map((size,i)=>{
  const data=fs.readFileSync(path.join(base,'icons','mark'+size+'.png'));
  const k=6+16*i;
  table[k]=table[k+1]=size%256;
  table.writeUInt16LE(1,k+4);table.writeUInt16LE(32,k+6);
  table.writeUInt32LE(data.length,k+8); table.writeUInt32LE(at,k+12);
  at+=data.length;return data;
});
const ico=edit.Data.IconFile.from(Buffer.concat([table,...blocks]));
const exe=PE.NtExecutable.from(fs.readFileSync(path.join(runtime,'electron.exe')),{ignoreCert:true});
const res=PE.NtExecutableResource.from(exe);
const entry=edit.Resource.IconGroupEntry.fromEntries(res.entries)[0];
edit.Resource.IconGroupEntry.replaceIconsForResource(res.entries,entry.id,entry.lang,ico.icons.map(i=>i.data));
const info=edit.Resource.VersionInfo.fromEntries(res.entries)[0];
const version=cfg.version.split('.').map(Number);
info.setFileVersion(...version,0,1033);
info.setProductVersion(...version,0,1033);
info.setStringValues({lang:1033,codepage:1200},{
  FileDescription:'用量与时区',ProductName:'TZSync',OriginalFilename:'TZSync.exe',
  InternalName:'TZSync',CompanyName:'TZSync',LegalCopyright:'TZSync · Electron contributors'
});
info.outputToResourceEntries(res.entries);
res.outputResource(exe);
const binary=Buffer.from(exe.generate());
fs.writeFileSync(path.join(dest,'TZSync.exe'),binary,{mode:0o755});
console.log('TZSync.exe',binary.length,hash.createHash('sha256').update(binary).digest('hex'));
put(path.join(base,'tz-test.html'),path.join(dest,'tz-test.html'));
for(const name of ['00-先读我.html','00-AGENTS-先读交接.md']) {
  if(fs.existsSync(path.join(base,name))) put(path.join(base,name),path.join(dest,name));
}
