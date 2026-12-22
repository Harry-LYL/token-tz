'use strict';
const {app,BrowserWindow,ipcMain,Menu,Tray,dialog,clipboard,nativeImage,session,screen,powerMonitor}=require('electron');
const fs=require('node:fs'),path=require('node:path');
const {pathToFileURL}=require('node:url');
const {createEngine}=require('./engine/engine.cjs');
const usage=require('./usage/collector.cjs');
const {Show,pets,defaults,parseSettings}=require('./model.cjs');
const {createIsland}=require('./island.cjs');

app.setName('TZSync');
app.setAppUserModelId('local.tzsync.windows');
const dir=path.join(app.getPath('appData'),'TZSyncWindows');
app.setPath('userData',dir);
const dataDir=path.join(dir,'Data'), prefs=path.join(dataDir,'settings.json');
const files=new Map(), windows=new Map(), images=new Map();
const engine=createEngine({dataDir});
const startup={path:process.execPath,args:['--background'],name:'TZSyncWindows'};
const busy={zone:false,usage:false};
let settings=defaults,tray,island,quitting=false,show,animation,usageState;
let nextZone=0,nextUsage=0,zoneJob,usageJob,preferences=Promise.resolve(),paused=false;
const now=()=>Date.now();
const fmt=(zone,options={hour:'2-digit',minute:'2-digit',hourCycle:'h23'})=>
  zone ? new Intl.DateTimeFormat('zh-CN',{timeZone:zone,...options}).format(new Date()) : '—';
const dayKey=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Shanghai'}).format(new Date());
const sumDay=row=>Object.values(row?.models||{}).reduce((a,n)=>a+n,0);
const compact=n=>new Intl.NumberFormat('zh-CN',{notation:'compact',maximumFractionDigits:1}).format(n);

function snapshot(){
  return {settings,pets,zone:engine.getState(),...usageState,busy,nextZone,nextUsage};
}
function notify() {
  if (quitting) return;
  for (const win of windows.values()) if (!win.isDestroyed() && !win.webContents.isLoadingMainFrame())
    win.webContents.send('snapshot',snapshot());
  tooltip();
}
function tooltip() {
  if (!tray || tray.isDestroyed()) return;
  const zone=engine.getState(), today=usageState.data.daily.find(r=>r.date===dayKey());
  const amount=usageState.data.daily.length?compact(sumDay(today)):'—';
  tray.setToolTip(['本地 '+fmt(settings.clock)+'    '+(zone.country||'出口')+' '+fmt(zone.zone),
    '今日 '+amount+' Token', zone.error|| (busy.zone?'正在检测出口':'单击看板  ·  右键菜单')].join('\n').slice(0,120));
}
function icon(key) {
  if (!images.has(key)) {
    const original=nativeImage.createFromPath(path.join(__dirname,'icons',key+'.png'));
    if (original.isEmpty()) throw Error('缺少托盘图标 '+key);
    images.set(key,original.resize({width:32,height:32,quality:'best'}));
  }
  return images.get(key);
}
let lastIcon;
function animate(reset=false) {
  clearTimeout(animation);
  if (quitting || paused) return;
  if (reset || !show) show=new Show(settings.pet,show?.pet);
  const h=Number(fmt(engine.getState().zone||settings.clock,{hour:'2-digit',hourCycle:'h23'}).slice(0,2));
  const [name,delay]=show.next(h<6||h>=19,settings.gentle);
  if (name!==lastIcon) {tray.setImage(icon(name));lastIcon=name;}
  animation=setTimeout(animate,delay);
}
function make(view,rect) {
  const dashboard=view==='index';
  const file=path.join(__dirname,'desktop',view+'.html');
  const win=new BrowserWindow({
    ...rect,show:false,title:'用量与时区',useContentSize:true,icon:path.join(__dirname,'icons','mark256.png'),
    autoHideMenuBar:true,backgroundColor:dashboard?'#f4f7fa':'#00000000',
    ...(dashboard?{minWidth:830,minHeight:600}:{transparent:true,frame:false,alwaysOnTop:true,
      resizable:false,maximizable:false,minimizable:false,skipTaskbar:true,hasShadow:false,focusable:view!=='pill'}),
    webPreferences:{preload:path.join(__dirname,'preload.cjs'),nodeIntegration:false,sandbox:true,
      contextIsolation:true,webviewTag:false,devTools:false,spellcheck:false}
  });
  windows.set(view,win);
  files.set(win.webContents.id,{url:pathToFileURL(file).href,view});
  const id=win.webContents.id;
  win.webContents.setWindowOpenHandler(()=>({action:'deny'}));
  win.webContents.on('will-navigate',event=>event.preventDefault());
  win.webContents.on('will-attach-webview',event=>event.preventDefault());
  win.webContents.on('did-finish-load',()=>win.webContents.send('snapshot',snapshot()));
  win.on('close',event=>{if(!quitting){event.preventDefault();win.hide();}});
  win.on('closed',()=>{windows.delete(view);files.delete(id);});
  win.loaded=win.loadFile(file);
  return win;
}
async function open() {
  island?.close();
  const size=screen.getPrimaryDisplay().workAreaSize;
  const win=windows.get('index') || make('index',{
    width:Math.min(1060,size.width-30),height:Math.min(790,size.height-52)
  });
  await win.loaded;
  if (win.isMinimized()) win.restore();
  win.show();win.focus();
}
async function refreshZone() {
  if (busy.zone && !zoneJob) return;
  if (zoneJob) return zoneJob;
  busy.zone=true;
  zoneJob=engine.check(settings).finally(()=>{
    zoneJob=null;busy.zone=false;nextZone=now()+settings.interval*1000;notify();
  });
  notify();return zoneJob;
}
async function refreshUsage() {
  if (usageJob) return usageJob;
  busy.usage=true;
  usageJob=usage.collect({dataDir}).then(result=>{usageState=result;}).finally(()=>{
    usageJob=null;busy.usage=false;nextUsage=now()+300000;notify();
  });
  notify();return usageJob;
}
function tick() {
  if (paused || quitting) return;
  if (now()>=nextZone&&!busy.zone) refreshZone().catch(report);
  if (now()>=nextUsage&&!busy.usage) refreshUsage().catch(report);
}
async function confirm(message,detail,button) {
  const options={type:'question',title:'用量与时区',message,detail,buttons:['取消',button],defaultId:0,cancelId:0,noLink:true};
  const win=windows.get('index');
  const result=await (win?.isVisible()?dialog.showMessageBox(win,options):dialog.showMessageBox(options));
  return result.response===1;
}
function savePrefs(next) {
  fs.mkdirSync(dataDir,{recursive:true});
  fs.writeFileSync(prefs+'.tmp',JSON.stringify(next),{mode:0o600,flush:true});
  fs.renameSync(prefs+'.tmp',prefs);
}
async function change(patch) {
  const next=parseSettings(patch,settings);
  if (next.auto && (!settings.auto||next.port!==settings.port)) {
    const ok=await confirm('让 Windows 系统时区跟随出口？',
      '这会影响整台电脑的任务栏时钟及读取系统时区的应用。仅在经本机 '+next.port+' 端口连续两次核验通过后执行，首次写入前保存还原点。关闭跟随会停止后续写入，恢复原时区请点“还原”。','开启跟随');
    if (!ok) return false;
  }
  const prev=settings;
  const schedule=next.port!==prev.port || next.auto!==prev.auto || next.interval!==prev.interval;
  if (next.startup!==prev.startup) {
    if (process.platform!=='win32') throw Error('登录启动仅适用于 Windows。');
    app.setLoginItemSettings({...startup,openAtLogin:next.startup});
    if (app.getLoginItemSettings(startup).openAtLogin!==next.startup) throw Error('登录启动项未生效，请检查 Windows 启动应用设置。');
  }
  savePrefs(next);settings=next;
  if (prev.pet!==next.pet||prev.gentle!==next.gentle) animate(true);
  if (next.island!==prev.island||next.islandOffset!==prev.islandOffset) island.reset();
  if (schedule) {
    engine.invalidate();
    if (zoneJob) await zoneJob;
    nextZone=0;tick();
  }
  notify();
  return true;
}
async function restore() {
  if (!engine.getState().canRestore) throw Error('当前没有可用的还原点。');
  if (!await confirm('恢复 Windows 原时区？','将关闭自动跟随，恢复至 '+engine.getState().original+'。','还原时区')) return false;
  savePrefs({...settings,auto:false});settings={...settings,auto:false};
  engine.invalidate();
  if (zoneJob) await zoneJob;
  busy.zone=true;notify();
  try {await engine.restore();}
  finally {busy.zone=false;nextZone=now()+1500;notify();}
  return true;
}
function serialized(job) {
  const next=preferences.then(job);
  preferences=next.catch(()=>{});
  return next;
}
function sender(event) {
  const page=files.get(event.sender.id);
  if (!page || event.senderFrame!==event.sender.mainFrame || page.url!==event.senderFrame.url) throw Error('不受信任的页面。');
  return page.view;
}
async function handle(event,name,payload) {
  try {
    const page=sender(event);
    if (page==='pill'&&name!=='showIsland') throw Error('此操作不可用。');
    if (page==='island'&&!['refresh','refreshUsage','refreshZone','open','hideIsland'].includes(name)) throw Error('此操作不可用。');
    let ok=true;
    switch(name) {
      case 'refresh':await Promise.all([refreshZone(),refreshUsage()]);break;
      case 'refreshUsage':await refreshUsage();break;
      case 'refreshZone':await refreshZone();break;
      case 'settings':ok=await serialized(()=>change(payload));break;
      case 'copyIP': {
        const ip=engine.getState().ip;
        if (!ip) throw Error('当前出口 IP 不可用。');
        clipboard.writeText(ip);break;
      }
      case 'terminal':await engine.terminal(settings);notify();break;
      case 'restore':ok=await serialized(restore);break;
      case 'open':await open();break;
      case 'showIsland':await island.open(page==='pill');break;
      case 'hideIsland':island.close();break;
      default:throw Error('此操作不可用。');
    }
    return {ok};
  } catch(error) {return {ok:false,error:error.message};}
}
function report(error) {
  if (!quitting) dialog.showErrorBox('用量与时区',error.message||'操作失败，请重试。');
}
function contextMenu() {
  const zone=engine.getState(),rows=usageState.data.daily;
  const petMenu=pets.map(p=>({label:p.name,type:'radio',checked:settings.pet===p.id,
    icon:icon(p.id==='random'?'mark32':p.id==='daylight'?'day':p.id+'-0-0').resize({width:16,height:16}),
    click:()=>serialized(()=>change({pet:p.id})).catch(report)}));
  const recent=Array.from({length:7},(_,i)=>{
    const date=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Shanghai'}).format(new Date(now()-i*86400000));
    const row=rows.find(row=>row.date===date);
    return {label:date+'     '+(row?sumDay(row).toLocaleString('zh-CN'):rows.length?'0':'—'),enabled:false};
  });
  tray.popUpContextMenu(Menu.buildFromTemplate([
    {label:'打开用量与时区',click:()=>open().catch(report)},
    {label:'本地 '+fmt(settings.clock)+'      '+(zone.country||'出口')+' '+fmt(zone.zone),enabled:false},
    {label:zone.error||('下次检查约 '+Math.max(0,Math.ceil((nextZone-now())/1000))+' 秒后'),enabled:false},
    {label:'近七天用量',submenu:recent},
    {type:'separator'},
    {label:'查看灵动岛摘要',click:()=>island.open().catch(report)},
    {label:'全部刷新',click:()=>Promise.all([refreshZone(),refreshUsage()]).catch(report)},
    {label:'托盘样式',submenu:petMenu},
    {type:'separator'},
    {label:'退出',click:()=>app.quit()}
  ]));
}
async function start() {
  Menu.setApplicationMenu(null);
  session.defaultSession.setPermissionRequestHandler((_web,_perm,cb)=>cb(false));
  session.defaultSession.setPermissionCheckHandler(()=>false);
  session.defaultSession.webRequest.onBeforeRequest({urls:['http://*/*','https://*/*']},(_,cb)=>cb({cancel:true}));
  try {settings=parseSettings(JSON.parse(fs.readFileSync(prefs,'utf8')),defaults,false);} catch {}
  if (process.platform==='win32') settings={...settings,startup:app.getLoginItemSettings(startup).openAtLogin};
  usageState=usage.readCached({dataDir});
  ipcMain.handle('state',event=>{sender(event);return snapshot();});
  ipcMain.handle('action',handle);
  tray=new Tray(icon('mark32'));
  tray.on('click',()=>open().catch(report));
  tray.on('right-click',contextMenu);
  tray.on('mouse-enter',tooltip);
  island=createIsland({screen,make,getSettings:()=>settings,main:()=>windows.get('index')});
  animate();
  tick();
  setInterval(tick,1000);
  setInterval(tooltip,15000);
  powerMonitor.on('suspend',()=>{paused=true;island.close();engine.invalidate();});
  powerMonitor.on('resume',()=>{paused=false;animate();nextZone=0;tick();});
  if (!process.argv.includes('--background')) await open();
}
if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance',()=>{if (tray) open().catch(report);});
  app.on('window-all-closed',()=>{});
  app.on('before-quit',()=>{quitting=true;engine.invalidate();tray?.destroy();});
  app.whenReady().then(start).catch(error=>{report(error);app.quit();});
}
