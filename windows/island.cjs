'use strict';
const {inside,layout} = require('./model.cjs');

// Poll only modifier / mouse buttons near the top strip. No keyboard hooks,
// window titles, process identifiers, screenshots or browser history.
function input(screen) {
  if (process.platform!=='win32') return null;
  try {
    const user=require('koffi').load('user32.dll');
    const key=user.func('int16_t __stdcall GetAsyncKeyState(int)');
    const foreground=user.func('void * __stdcall GetForegroundWindow()');
    const getRect=user.func('int __stdcall GetWindowRect(void *, void *)');
    const getClass=user.func('int __stdcall GetClassNameW(void *, void *, int)');
    const down=k=>(key(k)&0x8000)!==0;
    return {
      alt:()=>down(18), pressed:()=>down(1)||down(2)||down(4),
      guarded(bounds,pill) {
        const h=foreground(), r=Buffer.alloc(16),name=Buffer.alloc(512);
        if (!h || !getRect(h,r) || !getClass(h,name,256)) return true;
        const cls=name.toString('utf16le').split('\0')[0];
        if (['Progman','WorkerW','Shell_TrayWnd'].includes(cls)) return false;
        const left=r.readInt32LE(0),top=r.readInt32LE(4),right=r.readInt32LE(8),bottom=r.readInt32LE(12);
        const origin=screen.dipToScreenPoint({x:bounds.x,y:bounds.y});
        const end=screen.dipToScreenPoint({x:bounds.x+bounds.width-1,y:bounds.y+bounds.height-1});
        const a=screen.dipToScreenPoint({x:pill.x,y:pill.y});
        const b=screen.dipToScreenPoint({x:pill.x+pill.width-1,y:pill.y+pill.height-1});
        if (left>b.x || right<=a.x || top>b.y || bottom<=a.y) return false;
        const full=top<=origin.y+4 && bottom>=end.y-4;
        return full || /chrome_widgetwin|mozilla|ieframe|applicationframewindow|opera/i.test(cls);
      }
    };
  } catch { return null; }
}

function createIsland({screen,make,getSettings,main}) {
  const keys=input(screen);
  let island,pill,anchor=null,block=0,needAlt=false,flight=false;
  const visible=w=>w && !w.isDestroyed() && w.isVisible();
  const primary=()=>screen.getPrimaryDisplay().bounds;
  const locations=()=>layout(primary(),getSettings().islandOffset);
  function retract() {
    anchor=null;
    if (visible(pill)) pill.hide();
  }
  function close() {
    block=Date.now()+600;
    retract();
    if (visible(island)) island.hide();
  }
  async function open(fromPill=false) {
    if (fromPill && (!visible(pill) || (needAlt && !keys?.alt()))) { retract(); return; }
    if (flight) return;
    flight=true;
    try {
      retract();
      if (!island || island.isDestroyed()) {
        island=make('island',locations().island);
        island.on('blur',close);
      }
      await island.loaded;
      island.setBounds(locations().island);
      if (main()?.isVisible()) main().hide();
      island.show();
      island.focus();
    } finally { flight=false; }
  }
  async function hover() {
    if (flight || visible(island) || !getSettings().island || Date.now()<block) return;
    const p=screen.getCursorScreenPoint(), {trigger,pill:rect}=locations();
    if (!keys || p.y<rect.y || !inside(p,visible(pill)?rect:trigger)) { retract();return; }
    if (visible(pill)) {
      if (needAlt && !keys.alt()) retract();
      return;
    }
    if (keys.pressed()) { retract();return; }
    if (!anchor || Math.hypot(p.x-anchor.x,p.y-anchor.y)>4) {
      anchor={...p,at:Date.now()};return;
    }
    if (Date.now()-anchor.at<300) return;
    needAlt=keys.guarded(primary(),rect);
    if (needAlt && !keys.alt()) { retract();return; }
    if (!pill || pill.isDestroyed()) {
      pill=make('pill',rect);
      // Load without stealing the pointer if the mouse passed through while loading.
      await pill.loaded; return;
    }
    if (!pill.webContents.isLoadingMainFrame()) {
      pill.setBounds(rect);pill.showInactive();
    }
  }
  let timer;
  function reset() {
    close();
    clearInterval(timer);
    if (getSettings().island && keys) timer=setInterval(()=>hover().catch(retract),90);
  }
  screen.on('display-metrics-changed',reset);
  screen.on('display-removed',reset);
  reset();
  return { open,close,reset,available:!!keys };
}
module.exports={createIsland};
