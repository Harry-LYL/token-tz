'use strict';
const { pets, rhythms } = require('./icons/cast.json');
const cast = pets.map(p=>p.id).filter(id=>!['random','daylight'].includes(id));
const defaults = {
  port:1082, interval:60, auto:false, clock:'Asia/Shanghai',
  pet:'random', gentle:false, startup:false, island:true, islandOffset:0
};
function parseSettings(patch, base=defaults, strict=true) {
  if (!patch || typeof patch !== 'object' || Array.isArray(patch)) throw Error('无效设置');
  const result = {...base};
  for (const [key,v] of Object.entries(patch)) {
    let valid = false;
    if (key==='clock' && typeof v==='string' && v.length<100) {
      try { new Intl.DateTimeFormat('zh-CN',{timeZone:v}); valid=true; } catch {}
    } else if (key==='pet') valid = pets.some(p=>p.id===v);
    else if (Number.isInteger(v)) {
      if (key==='port') valid = v>=1 && v<=65535;
      if (key==='interval') valid = v>=60 && v<=3600;
      if (key==='islandOffset') valid = Math.abs(v)<=480;
    } else if (typeof defaults[key]==='boolean') valid=typeof v==='boolean';
    if (valid) result[key]=v;
    else if (strict) throw Error('设置值无效，请检查输入。');
  }
  return result;
}
function pick(n) { return Math.floor(Math.random()*n); }
class Show {
  constructor(style, avoid) {
    this.style=style; this.bag=[]; this.pet=style; this.rhythm=pick(rhythms.length);
    this.step=0; this.trick=pick(2); this.toys=true; this.second=false;
    if (style==='random') this.choose(avoid);
  }
  choose(avoid) {
    if (!this.bag.length) {
      const list=this.bag=[...cast];
      for (let i=list.length-1;i>0;--i) {
        const j=pick(i+1);
        [list[i],list[j]]=[list[j],list[i]];
      }
      const k=list.length-1;
      if (list[k]===avoid) {
        const j=pick(k);
        [list[j],list[k]]=[list[k],list[j]];
      }
    }
    this.pet=this.bag.pop();
  }
  next(night, gentle) {
    if (this.pet==='daylight') return [night?'night':'day',30000];
    let [pose,delay]=rhythms[this.rhythm][this.step];
    let act=this.trick;
    if (this.pet==='cat') act=this.toys ? this.trick+2 : night && !this.trick ? 4 : this.trick;
    const icon=this.pet+'-'+act+'-'+(gentle?0:pose);
    if (gentle || ++this.step===rhythms[this.rhythm].length) {
      this.step=0;
      this.rhythm=(this.rhythm+1+pick(rhythms.length-1))%rhythms.length;
      if (this.second && this.pet==='cat') this.toys=!this.toys;
      if (this.second && this.style==='random') {
        this.choose(this.pet); this.trick=pick(2);
      } else this.trick=1-this.trick;
      this.second=!this.second;
    }
    return [icon,gentle?4000:delay];
  }
}
function inside(p,r,margin=0) {
  return p.x>=r.x-margin && p.x<r.x+r.width+margin && p.y>=r.y-margin && p.y<r.y+r.height+margin;
}
function layout(bounds,offset) {
  function rect(w,h,y) {
    const width=Math.min(w,bounds.width),height=Math.min(h,bounds.height);
    const left=Math.round((bounds.width-width)/2)+offset;
    return { x:bounds.x+Math.max(0,Math.min(left,bounds.width-width)), y:bounds.y+y, width,height };
  }
  const pill=rect(138,32,3);
  return {pill, trigger:{x:pill.x+31,y:pill.y,width:76,height:18}, island:rect(636,254,5)};
}
module.exports={parseSettings,defaults,Show,pets,inside,layout,cast};
