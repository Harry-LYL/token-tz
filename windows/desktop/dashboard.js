'use strict';
const D = window.TOKEN_DATA || {daily:[],modelTotals:[]};
const fmt = compactTokens;
const fmtFull = n => n.toLocaleString('en-US');
const pct = (n,total) => !total?'0%':n/total<.001&&n>0?'<0.1%':(n/total*100).toFixed(1)+'%';
const ALL_MODELS = [];
const FAM_ORDER = ['GPT','DeepSeek','Kimi','Gemini','Claude','Qwen','GLM','MiniMax','Doubao','其他'];
const FAM_BASE = {GPT:'#799f80',DeepSeek:'#708ac4',Kimi:'#e37e38',Gemini:'#398cd8',Claude:'#5b8db8',
  Qwen:'#b0915f',GLM:'#9576b1',MiniMax:'#ca7d8b',Doubao:'#bc846a','其他':'#9a9080'};
function lineColor(f,index){
  const n=parseInt(FAM_BASE[f].slice(1),16),amount=Math.min(.59,index*.16);
  const mix=c=>Math.round(c+(255-c)*amount);
  return `rgb(${mix(n>>16)},${mix((n>>8)&255)},${mix(n&255)})`;
}
// Offline snapshots produced before modelAliases was introduced. Only attested
// Antigravity IDs qualify. A fresh alias map (even an empty one) takes priority.
const legacyAliases = {
  model_placeholder_m427:'Gemini 4 Carbon (High)',
  model_placeholder_m525:'Gemini 4 Hydrogen (High)',
  model_placeholder_m530:'Gemini 4 Hydrogen (High)',
  model_placeholder_m532:'Gemini 4 Neon (High)',
  model_placeholder_m535:'Gemini 4 Neon (XHigh)'
};
function canonicalModel(m){
  const key=String(m).trim().toLowerCase().replace(/^(?:\[[^\]]+\]\s*)+/, '').split('/').pop()
    .replace(/^(?:openai|anthropic|moonshot|google|antigravity|vertexai|google_genai):/,'');
  const aliases=D.metadata?.modelAliases??legacyAliases;
  return Object.hasOwn(aliases,key)?aliases[key]:key;
}
function familyOf(m){
  const s=canonicalModel(m).toLowerCase();
  if(/^minimax/.test(s)) return 'MiniMax';
  if(/^(?:gpt(?:-|\d)|o[134](?:-|$)|chatgpt)/.test(s)) return 'GPT';
  if(/^(?:claude-|sonnet-|opus-|haiku-)/.test(s)) return 'Claude';
  if(/^(?:kimi|k\d(?:[.-]|$))/.test(s)) return 'Kimi';
  if(/^glm/.test(s)) return 'GLM';
  if(/^qwen/.test(s)) return 'Qwen';
  if(/^gemini/.test(s)) return 'Gemini';
  if(/^deepseek/.test(s)) return 'DeepSeek';
  if(/^doubao/.test(s)) return 'Doubao';
  return '其他';
}
function lineKey(m){
  const s=canonicalModel(m), f=familyOf(m);
  if(f==='GPT') return s.replace(/^gpt-?/,'GPT ').replace(/^chatgpt-?/,'ChatGPT ')
    .replace(/-(sol|terra|luna|astra|mini|nano|pro|codex|turbo|preview|latest)/g,' $1')
    .replace(/\b(sol|terra|luna|astra)\b/g,v=>v[0].toUpperCase()+v.slice(1));
  if(f==='Claude'){
    const body=s.replace(/^claude-/,''), match=body.match(/^(sonnet|opus|haiku)-(\d+)(?:[-.](\d{1,2})(?=-|$))?(.*)$/);
    if(match) return match[1][0].toUpperCase()+match[1].slice(1)+' '+match[2]+(match[3]?'.'+match[3]:'')+match[4];
    return 'Claude '+body;
  }
  if(f==='Kimi'){
    if(s==='kimi-for-coding') return 'Kimi for Coding';
    return s.replace(/^kimi-?/,'').replace(/^k/,'K') || 'Kimi';
  }
  if(f==='GLM') return s.replace(/^glm-?/,'GLM ');
  if(f==='Qwen') return s.replace(/^qwen-?/,'Qwen ');
  if(f==='Gemini'){
    if(s.startsWith('Gemini ')) return s;
    return s.replace(/^gemini[-_ ]?/,'Gemini ').replace(/[-_]/g,' ')
      .replace(/\b(pro|flash|lite|preview|neon|hydrogen|carbon|high|low|ultra)\b/g,v=>v[0].toUpperCase()+v.slice(1))
      .replace(/\bxhigh\b/g,'XHigh').trim();
  }
  if(f==='MiniMax') return s.replace(/^minimax-?/,'MiniMax ').replace(/ m(?=\d)/,' M').trim();
  if(f==='DeepSeek') return s.replace(/^deepseek-?/,'DeepSeek ');
  if(f==='Doubao') return s.replace(/^doubao-?/,'Doubao ');
  return s;
}
const esc = s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const LINE_META=Object.create(null), LINE_ORDER=[], modelToId=Object.create(null);
function indexModels(){
  ALL_MODELS.splice(0,ALL_MODELS.length,...new Set([...D.modelTotals.map(m=>m.model),...D.daily.flatMap(d=>Object.keys(d.models))]));
  for(const obj of [LINE_META,modelToId]) for(const key of Object.keys(obj)) delete obj[key];
  LINE_ORDER.length=0;
  for(const m of ALL_MODELS){
    const fam=familyOf(m),line=lineKey(m),id=fam+'|'+line;
    modelToId[m]=id;
    if(!LINE_META[id]){ LINE_META[id]={fam,line,members:[]}; LINE_ORDER.push(id); }
    LINE_META[id].members.push(m);
  }
}
indexModels();
const allDates = D.daily.map(d=>d.date);
const el=id=>document.getElementById(id);
const fromEl=el('from'),toEl=el('to');
const defaultRange=7;
const periodStorage='embeddedUsageRange.v2';
function readPeriod(){
  try{
    const saved=JSON.parse(localStorage.getItem(periodStorage));
    if([1,7,14,30,90,0,'month'].includes(saved?.range))return {range:saved.range};
    const valid=d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&Number.isFinite(Date.parse(d));
    if(saved?.range===null&&valid(saved.from)&&valid(saved.to)&&saved.from<=saved.to)
      return {range:null,from:saved.from,to:saved.to};
  }catch{}
  return {range:defaultRange};
}
function savePeriod(){
  const {range,from,to}=state;
  try{localStorage.setItem(periodStorage,JSON.stringify({range,from,to}));}catch{}
}
const state={lines:new Set(LINE_ORDER),from:'',to:'',...readPeriod(),grain:'day',solo:null};
const periodFor=b=>b.dataset.d==='month'?'month':Number(b.dataset.d);
function rangeLabel(range){
  if(range===null)return '所选区间';
  if(range===0)return '全部';
  if(range===1)return '今日';
  if(range==='month')return '本月';
  return '近 '+range+' 天';
}
function shanghaiToday(){
  const parts=new Intl.DateTimeFormat('en-US',{timeZone:'Asia/Shanghai',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());
  const fields=Object.fromEntries(parts.map(({type,value})=>[type,value]));
  return [fields.year,fields.month,fields.day].join('-');
}
// The collector emits Shanghai calendar dates. Shift the labels in UTC so
// the system timezone and DST never change the day or its week.
const dayMs=86400000;
function dayShift(date,amount){return new Date(Date.parse(date)+amount*dayMs).toISOString().slice(0,10);}
function updatePeriod(){
  if(state.range===1||state.range==='month'){
    state.to=shanghaiToday();
    state.from=state.range===1?state.to:state.to.slice(0,8)+'01';
  }else if(state.range!==null){
    state.to=allDates.at(-1)||(state.range?shanghaiToday():'');
    state.from=state.range&&state.to?dayShift(state.to,1-state.range):allDates[0]||'';
  }
  fromEl.value=state.from;toEl.value=state.to;
  document.querySelectorAll('#seg button').forEach(b=>{
    const on=periodFor(b)===state.range;
    b.classList.toggle('on',on);b.setAttribute('aria-pressed',on);
  });
}
function choosePeriod(n){state.range=n;updatePeriod();savePeriod();render();}
function changeDate(start){
  state.range=null;
  state.from=fromEl.value||allDates[0]||'';
  state.to=toEl.value||allDates.at(-1)||'';
  if(state.from>state.to){if(start)state.to=state.from;else state.from=state.to;}
  choosePeriod(null);
}
fromEl.onchange=()=>changeDate(true);toEl.onchange=()=>changeDate(false);
document.querySelectorAll('#seg button').forEach(b=>b.onclick=()=>choosePeriod(periodFor(b)));
document.querySelectorAll('#grain button').forEach(b=>b.onclick=()=>{
  state.grain=b.dataset.grain;
  document.querySelectorAll('#grain button').forEach(x=>{
    x.classList.toggle('on',x===b);x.setAttribute('aria-pressed',x===b);
  });
  render();
});
const byFamily=f=>LINE_ORDER.filter(id=>LINE_META[id].fam===f);
const dot=f=>`<i class="key-dot" style="--tone:${FAM_BASE[f]}"></i>`;
function showModels(ids,solo=null){
  state.lines=new Set(ids);state.solo=solo;el('modelList').scrollTop=0;
  render();
}
function isolateFamily(f){
  if(state.solo===f)showModels(LINE_ORDER);
  else {expanded.add(f);showModels(byFamily(f),f);}
}
el('selectAll').onclick=el('resetFilters').onclick=()=>showModels(LINE_ORDER);
el('clearAll').onclick=()=>showModels([]);
el('resetAll').onclick=()=>{state.range=defaultRange;updatePeriod();savePeriod();showModels(LINE_ORDER);};
function renderChips(){
  const query=el('query').value.trim().toLowerCase();
  const matching=LINE_ORDER.filter(id=>[id,...LINE_META[id].members].some(v=>v.toLowerCase().includes(query)));
  const selected=state.lines.size,all=selected===LINE_ORDER.length;
  el('selectionCount').textContent=`已选 ${selected} / ${LINE_ORDER.length} 个型号`;
  el('selSummary').textContent=all?`已选全部 ${selected} 个型号`:state.solo|| (selected===1?LINE_META[[...state.lines][0]].line:`已选 ${selected} / ${LINE_ORDER.length} 个型号`);
  el('selSummary').hidden=all;
  el('chipFold').classList.toggle('active',!all);
  el('resetFilters').hidden=all;
  el('onlyFound').hidden=!query||!matching.length;
  el('onlyFound').onclick=()=>{showModels(matching);closePopups();};
  el('chips').innerHTML=FAM_ORDER.map(f=>{
    const ids=matching.filter(id=>LINE_META[id].fam===f);
    if(!ids.length)return '';
    const list=ids.map(id=>{
      const on=state.lines.has(id);
      return `<button class="chip${on?' on':''}" aria-pressed="${on}" data-id="${esc(id)}" title="${esc(LINE_META[id].members.join('、'))}">${esc(LINE_META[id].line)}</button>`;
    }).join('');
    return `<div class="fam"><div class="fam-group"><button class="fam-name" data-f="${f}" title="整组选中或取消">${dot(f)}${f}</button><button class="only" data-f="${f}" aria-label="只看${f}">只看该组</button></div><div class="fam-models">${list}</div></div>`;
  }).join('')||'<div class="ranking-empty">没有匹配的型号</div>';
  document.querySelectorAll('.chip').forEach(b=>b.onclick=()=>{
    const id=b.dataset.id;
    if(state.lines.has(id))state.lines.delete(id);else state.lines.add(id);
    showModels(state.lines);
  });
  document.querySelectorAll('.fam-name').forEach(b=>b.onclick=()=>{
    const ids=byFamily(b.dataset.f),remove=ids.every(id=>state.lines.has(id));
    ids.forEach(id=>remove?state.lines.delete(id):state.lines.add(id));
    showModels(state.lines);
  });
  document.querySelectorAll('.only').forEach(b=>b.onclick=()=>{showModels(byFamily(b.dataset.f),b.dataset.f);closePopups();});
}
el('query').oninput=renderChips;
const chartEl=el('dailyChart'),chart=echarts.init(chartEl);
const plots=[chart];
let trendSize='';
function chartSize(){return chartEl.clientWidth+'x'+chartEl.clientHeight;}
function layout(){
  // Commit each surface at the final grid size before the first frame is presented.
  for(const plot of plots)plot.resize();
  // Re-evaluate label density when a window crosses a size threshold.
  if(summary&&trendSize!==chartSize())renderTrend(summary);
  for(const plot of plots)plot.getZr?.().flush();
}
window.addEventListener('resize',layout);
if(window.ResizeObserver){
  const observer=new ResizeObserver(layout);
  observer.observe(chartEl);
}
// Body-mounted tooltips escape card clipping; coordinates stay inside the window.
function usageTooltipOptions(host){
  return {renderMode:'html',appendToBody:true,confine:false,className:'usage-chart-tooltip',
    position:(point,params,dom,rect,size)=>{
      const bounds=host.getBoundingClientRect(),[width,height]=size.contentSize,pad=8,gap=12;
      const x=bounds.left+point[0],y=bounds.top+point[1];
      // Keep the model list visible. Anchor to the hovered column so the
      // popup stays still while moving across that column's hit area.
      if(host===chartEl&&bounds.width>=width){
        const center=Array.isArray(params)?chart.convertToPixel?.({xAxisIndex:0},params[0]?.dataIndex):null;
        const at=Number.isFinite(center)?center:point[0];
        const side=at>bounds.width/2?at-width-26:at+26;
        const left=Math.min(bounds.width-width,Math.max(0,side));
        const top=Math.max(0,Math.min(point[1]-height/2,bounds.height-height));
        return [left,Math.max(pad,Math.min(bounds.top+top,window.innerHeight-height-pad))-bounds.top];
      }
      let left=x+gap,top=y+gap;
      if(left+width>window.innerWidth-pad)left=x-width-gap;
      if(top+height>window.innerHeight-pad)top=y-height-gap;
      return [Math.max(pad,Math.min(left,window.innerWidth-width-pad))-bounds.left,
        Math.max(pad,Math.min(top,window.innerHeight-height-pad))-bounds.top];
    }};
}
// Use a single daily series for all views. Include zero days inside the selected
// calendar interval so average, peak and weekly buckets use the same denominator.
// Comparison requires a record for every day in the preceding window.
// Missing records and a measured zero must remain distinct.
function previousTotal(daily,span){
  if(!span||span>daily.size)return null;
  let total=0;
  for(let i=1;i<=span;i++){
    const row=daily.get(dayShift(state.from,-i));
    if(!row)return null;
    for(const [model,n] of Object.entries(row.models))if(state.lines.has(modelToId[model]))total+=n;
  }
  return total;
}
function summarize(){
  const active=LINE_ORDER.filter(id=>state.lines.has(id)),perLine=Object.fromEntries(active.map(id=>[id,0]));
  const days=[],available={},daily=new Map(D.daily.map(row=>[row.date,row]));
  const first=Date.parse(state.from),last=Date.parse(state.to);
  const span=Math.max(0,(last-first)/dayMs+1)||0;
  let total=0,peak=null,used=0;
  // Inputs can temporarily contain a year far outside the dataset during editing.
  const gapLimit=3660;
  const dates=span<=gapLimit?Array.from({length:span},(_,i)=>dayShift(state.from,i)):allDates.filter(d=>d>=state.from&&d<=state.to);
  for(const date of dates){
    const row=daily.get(date),day={date,tokens:0,lines:{}};
    if(row)for(const [model,n] of Object.entries(row.models)){
      const id=modelToId[model],fam=LINE_META[id].fam;
      available[fam]=(available[fam]||0)+n;
      if(!state.lines.has(id)||!n)continue;
      day.lines[id]=(day.lines[id]||0)+n;
      day.tokens+=n;perLine[id]+=n;
    }
    if(day.tokens){
      used++;
      if(!peak||peak.tokens<day.tokens)peak=day;
    }
    total+=day.tokens;days.push(day);
  }
  const ranked=active.filter(id=>perLine[id]>0).sort((a,b)=>perLine[b]-perLine[a]);
  const groups=FAM_ORDER.map(f=>{
    const ids=ranked.filter(id=>LINE_META[id].fam===f);
    return {f,ids,total:ids.reduce((sum,id)=>sum+perLine[id],0)};
  }).filter(g=>g.total).sort((a,b)=>b.total-a.total);
  const previous=previousTotal(daily,span);
  return {days,span,used,total,peak,previous,available,perLine,ranked,groups};
}
function bucketsFor(days){
  if(state.grain==='day')return days;
  const bins=new Map();
  for(const d of days){
    const key=state.grain==='month'?d.date.slice(0,7):dayShift(d.date,-((new Date(d.date).getUTCDay()+6)%7));
    if(!bins.has(key))bins.set(key,{date:d.date,lines:{},tokens:0});
    const bin=bins.get(key);bin.end=d.date;bin.tokens+=d.tokens;
    for(const [id,n] of Object.entries(d.lines))bin.lines[id]=(bin.lines[id]||0)+n;
  }
  return [...bins.values()];
}
function detailTip(bin){
  if(!bin)return '';
  const sorted=Object.entries(bin.lines).sort((a,b)=>b[1]-a[1]);
  const label=bin.end&&bin.end!==bin.date?bin.date+' – '+bin.end:bin.date;
  const limit=Math.max(4,Math.floor((Math.min(window.innerHeight-28,chartEl.clientHeight||window.innerHeight)-78)/22));
  const rows=sorted.slice(0,limit).map(([id,n])=>{
    const {line,fam}=LINE_META[id];
    return `<div class="chart-tip-line"><span>${dot(fam)}${esc(line)}</span><b>${fmt(n)}</b></div>`;
  });
  if(sorted.length>limit)rows.push(`<div class="chart-tip-line">其余 ${sorted.length-limit} 个型号<b>${fmt(sorted.slice(limit).reduce((s,p)=>s+p[1],0))}</b></div>`);
  return `<div class="chart-tip-head">${label}<b>${fmtFull(bin.tokens)} tokens</b></div>${rows.join('')||'当日无用量'}`;
}
const darkMode=window.matchMedia?.('(prefers-color-scheme: dark)');
function chartTheme(){
  const dark=darkMode?.matches,card=dark?'#242830':'#fff',grid=dark?'#383f4b':'#e4eaf2';
  return {card,grid,label:dark?'#abb6c8':'#6a7c95',axis:dark?'#4d5968':'#d5dfeb',
    tooltip:{backgroundColor:card,borderColor:grid,textStyle:{color:dark?'#f2f5fa':'#303b4d',fontSize:12},
      extraCssText:'border-radius:10px;box-shadow:0 5px 22px #15264216;',transitionDuration:0}};
}
// Use one rounded silhouette per column. Paired stops keep boundaries at the
// exact token ratios, even when the last model accounts for less than one pixel.
function columnFill(bin,groups){
  const stops=[];
  let sum=0;
  function segment(value,color){
    if(!value)return;
    stops.push({offset:sum/bin.tokens,color});
    sum+=value;
    stops.push({offset:sum/bin.tokens,color});
  }
  for(const {f,ids} of groups){
    if(groups.length===1){
      ids.forEach((id,i)=>segment(bin.lines[id]||0,lineColor(f,i)));
    }else{
      segment(ids.reduce((n,id)=>n+(bin.lines[id]||0),0),FAM_BASE[f]);
    }
  }
  return {type:'linear',x:0,y:1,x2:0,y2:0,colorStops:stops};
}
const axisNumber=n=>fmt(n).replace(/\.0+([KMB])$/,'$1');
function columnLayout(count){
  const slot=((chartEl.clientWidth||640)-58)/Math.max(count,1);
  return {totals:count>1&&count<=12&&slot>=56,
    weekdays:state.grain==='day'&&count<=8&&slot>=53&&(chartEl.clientHeight||330)>255,
    maxLabels:Math.max(3,Math.floor(((chartEl.clientWidth||640)-55)/(state.grain==='day'?42:61))),
    width:count<=8?'36%':count<=15?'49%':count<=60?'63%':'76%',
    radius:count<=8?6:count<=15?4:count<=35?3:count<=65?2:0};
}
function drawColumns(bins,groups,theme,style,showTotals){
  const daily=state.grain==='day',today=shanghaiToday(),dark=darkMode?.matches;
  const ink=dark?'#e1e8f1':'#35475d',accent=dark?'#ffad75':'#b44e15';
  const peak=Math.max(0,...bins.map(bin=>bin.tokens));
  const labels=bins.map(d=>state.grain==='month'?d.date.slice(0,7):d.date.slice(5));
  function dateText(label,i){
    if(!daily)return label;
    const date=bins[i].date;
    if(!style.weekdays)return label.replace('-','/');
    const weekday=date===today?'今天':'周'+'日一二三四五六'[new Date(date).getUTCDay()];
    const tag=date===today?'today':'day';
    return '{'+tag+'|'+weekday+'}\n{date|'+label.replace('-','/')+'}';
  }
  const columns=bins.map(bin=>{
    if(!bin.tokens)return 0;
    const high=bin.tokens===peak;
    return {value:bin.tokens,
      itemStyle:{color:columnFill(bin,groups),borderRadius:[style.radius,style.radius,0,0]},
      label:{show:showTotals,formatter:fmt(bin.tokens),position:'top',distance:8,
        fontSize:11.5,fontWeight:high?650:500,color:high?ink:theme.label,backgroundColor:theme.card,padding:[1,4]}};
  });
  chart.setOption({
    animation:false,tooltip:{...usageTooltipOptions(chartEl),...theme.tooltip,trigger:'axis',
      axisPointer:{type:'line',lineStyle:{color:theme.axis,type:'dashed',width:1},z:0},
      formatter:params=>detailTip(bins[params[0]?.dataIndex])},
    grid:{left:4,right:9,top:showTotals?26:14,bottom:5,containLabel:true},
    xAxis:{type:'category',data:labels,
      axisLine:{lineStyle:{color:theme.axis}},axisTick:{show:false},
      axisLabel:{color:theme.label,fontSize:11,margin:10,hideOverlap:true,showMaxLabel:true,
        formatter:dateText,rich:{day:{color:ink,fontSize:11.5,lineHeight:18},
          today:{color:accent,fontSize:11.5,fontWeight:600,lineHeight:18},date:{color:theme.label,fontSize:10.5,lineHeight:16}},
        interval:i=>i===bins.length-1||i%Math.ceil(bins.length/style.maxLabels)===0&&bins.length-i>1}},
    yAxis:{type:'value',splitNumber:4,minInterval:1,splitLine:{lineStyle:{color:theme.grid,type:[3,4]}},
      axisLabel:{color:theme.label,fontSize:10.5,margin:10,formatter:axisNumber}},
    series:[{type:'bar',name:'用量',barWidth:style.width,barMaxWidth:32,emphasis:{disabled:true},
      data:columns}]
  },{notMerge:true});
}
function renderTrend({days,groups,available,total,used,peak}){
  const bins=bucketsFor(days),theme=chartTheme();
  el('chartTitle').textContent={day:'每日用量',week:'每周用量',month:'每月用量'}[state.grain];
  const activeDays=days.filter(d=>d.tokens);
  const first=activeDays[0]?.date,last=activeDays.at(-1)?.date;
  const zoom=first&&state.grain==='day'&&(Date.parse(last)-Date.parse(first))/dayMs+1<days.length/2;
  el('focusDays').hidden=!zoom;
  const style=columnLayout(bins.length);
  const showTotals=style.totals&&bins.filter(bin=>bin.tokens).length>1;
  const showPeak=state.grain==='day'&&used>1&&!showTotals;
  el('chartHint').hidden=!showPeak;
  el('chartHint').textContent=showPeak?'峰值 '+peak.date.slice(5).replace('-','/')+' · '+fmt(peak.tokens):'';
  if(zoom){
    el('focusDays').textContent='聚焦活跃时段';
    el('focusDays').onclick=()=>{state.from=first;state.to=last;choosePeriod(null);};
  }
  const families=Object.keys(available).filter(f=>available[f]>0).sort((a,b)=>available[b]-available[a]);
  el('chartKeys').innerHTML=families.map(f=>{
    const on=state.solo===f;
    return `<button class="pill${on?' active':''}" data-f="${f}" aria-pressed="${on}" style="opacity:${byFamily(f).some(id=>state.lines.has(id))?1:.52}" title="${on?'恢复全部模型':'只看 '+f}">${dot(f)}${f}</button>`;
  }).join('');
  document.querySelectorAll('#chartKeys .pill').forEach(b=>b.onclick=()=>isolateFamily(b.dataset.f));
  el('noData').hidden=!!total;
  el('resetAll').hidden=!D.daily.length;
  el('blankHint').textContent=D.daily.length?'当前筛选范围内没有用量':'暂无本机记录';
  trendSize=chartSize();
  drawColumns(bins,groups,theme,style,showTotals);
}
// Default to a compact list, with the last expanded families kept between visits.
function expandedGroups(){
  try{return new Set(JSON.parse(localStorage.getItem('expandedFamilies')||'[]'));}catch{return new Set();}
}
const expanded=expandedGroups();
let summary=null;
function toggleVend(f){
  expanded.has(f)?expanded.delete(f):expanded.add(f);
  try{localStorage.setItem('expandedFamilies',JSON.stringify([...expanded]));}catch{}
  renderRanking(summary);
  if(expanded.has(f)){
    const list=el('modelList'),group=list.querySelector(`.vgroup[data-f="${f}"]`);
    if(!group)return;
    const card=list.getBoundingClientRect(),box=group.getBoundingClientRect();
    if(box.bottom>card.bottom||box.top<card.top)list.scrollTop+=box.top-card.top;
  }
}
function renderShareBar(groups,total){
  const bar=el('shareBar'),scope=el('rankingScope'),label=scope.textContent;
  bar.hidden=!groups.length;
  bar.innerHTML=groups.map(({f,total:n})=>{
    const text=f+' · '+fmt(n)+' · '+pct(n,total);
    const action=state.solo===f?'恢复全部型号':'只看 '+f;
    return `<button data-f="${f}" data-label="${esc(text)}" aria-label="${esc(text)}，${action}" aria-pressed="${state.solo===f}" title="${action}" style="width:${n/total*100}%;background:${FAM_BASE[f]}"></button>`;
  }).join('');
  document.querySelectorAll('#shareBar button').forEach(b=>{
    b.onmouseenter=b.onfocus=()=>{scope.textContent=b.dataset.label;};
    b.onmouseleave=b.onblur=()=>{scope.textContent=label;};
    b.onclick=()=>isolateFamily(b.dataset.f);
  });
}
function renderRanking(data){
  const {perLine,groups,ranked,total}=data;
  el('rankingScope').textContent=groups.length?`${groups.length} 个厂商 · ${ranked.length} 个型号`:'暂无用量';
  renderShareBar(groups,total);
  const chev='<svg class="vchev" viewBox="0 0 14 14"><path d="m3 5 4 4 4-4"/></svg>';
  el('modelList').innerHTML=groups.map((g,index)=>{
    const {f}=g,open=expanded.has(f);
    const rows=g.ids.map((id,i)=>`<button class="mrow" data-id="${esc(id)}" title="只看 ${esc(LINE_META[id].line)} · ${fmtFull(perLine[id])} tokens">
      <span class="mmeta"><span class="name">${esc(LINE_META[id].line)}</span><span class="num">${fmt(perLine[id])}</span></span>
      <span class="track"><span class="fill" style="width:${perLine[id]/perLine[g.ids[0]]*100}%;background:${lineColor(f,i)}"></span></span></button>`).join('');
    return `<div class="vgroup${open?'':' collapsed'}" data-f="${f}" style="--tone:${FAM_BASE[f]}">
      <button class="vhead" data-f="${f}" aria-expanded="${open}" title="${open?'收起':'展开'}${f}型号 · ${fmtFull(g.total)} tokens">
        <span class="vtop"><span class="vindex">${String(index+1).padStart(2,'0')}</span><span class="vdot" style="background:${FAM_BASE[f]}"></span>
          <span class="vname">${f}</span>${chev}<span class="vstats"><span class="vtot">${fmt(g.total)}</span><span class="vpct">${esc(pct(g.total,total))}</span></span></span>
        <span class="vendor-track"><span class="vendor-fill" style="width:${g.total/total*100}%"></span></span>
      </button><div class="vrows">${rows}</div></div>`;
  }).join('')||'<div class="ranking-empty">当前筛选范围内没有用量</div>';
  document.querySelectorAll('#modelList .vhead').forEach(b=>b.onclick=()=>toggleVend(b.dataset.f));
  document.querySelectorAll('#modelList .mrow').forEach(b=>b.onclick=()=>showModels([b.dataset.id]));
}
function selectionSummary(){
  const {total,span,used,previous}=summary;
  const {range,from,to}=state;
  return {rangeLabel:rangeLabel(range),total,span,used,previous,from,to};
}
function renderMetrics({total,span,used,previous,from,to,rangeLabel}){
  const single=span===1;
  const secondary=single?previous:span?Math.round(total/span):null;
  const label=rangeLabel==='全部'?'历史总量':rangeLabel==='所选区间'?'所选用量':rangeLabel+'用量';
  let comparison=single?from:'共 '+span+' 个自然日';
  if(previous>0){
    const ratio=(total/previous-1)*100;
    const amount=ratio>9999?'>9999%':Math.abs(ratio).toFixed(1)+'%';
    comparison=(single?'较前一日':'较前 '+span+' 天')+(Math.abs(ratio)<0.05?' 持平':(ratio>0?'  ↑ ':'  ↓ ')+amount);
  }
  const metric=(id,title,n,text,tooltip)=>{
    const card=el(id);
    card.querySelector('span').textContent=title;
    card.querySelector('b').textContent=n===null||!D.daily.length?'—':fmt(n);
    card.querySelector('small').textContent=D.daily.length?text:'暂无记录';
    card.title=tooltip+(!D.daily.length||n===null?'':' · '+fmtFull(n)+' tokens');
  };
  metric('total',label,total,comparison,from+' 至 '+to);
  metric('avg',single?'前一日用量':'日均用量',secondary,single?(previous===null?'暂无对照':dayShift(from,-1)):'活跃 '+used+' 天',single?'前一个自然日相同模型的用量':'按全部所选自然日计算，包括无记录的日期');
}
function render(){
  summary=summarize();
  renderMetrics(selectionSummary());
  renderChips();renderTrend(summary);renderRanking(summary);
  layout();
}
function renderUsageFreshness(status={}){
  const at=new Date(D.metadata?.refreshedAt||''),valid=Number.isFinite(at.getTime());
  const label=valid?at.toLocaleString('zh-CN',{timeZone:'Asia/Shanghai',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hour12:false}):'时间未知';
  const stale=!valid||Date.now()-at.getTime()>20*60*1000;
  const sources=D.metadata?.sources||[],harness=sources.find(s=>s.id==='deepseek-harness-local');
  const busy=status.state==='refreshing',failed=status.state==='failed';
  el('sourceToggle').classList.toggle('warn',!busy&&(stale||failed));
  el('sourceToggle').classList.toggle('busy',busy);
  if(!D.daily.length) el('blankHint').textContent=busy?'正在读取本机用量…':failed?'用量采集失败，请在设置中查看详情':'暂无本机记录，使用支持的客户端后再刷新';
  const gemini=byFamily('Gemini'),geminiTokens=D.modelTotals.filter(m=>gemini.includes(modelToId[m.model])).reduce((s,m)=>s+m.tokens,0);
  el('sources').innerHTML=`<div class="pop-title"><b>本机数据来源</b><small>每 5 分钟自动更新</small></div>
    <div>${valid?'最近更新于 '+label+'（上海时间）':'暂无本机记录'}</div>
    ${sources.map(s=>`<div class="source-row"><span>${s.id==='ccusage'?'ccusage':'DeepSeek Harness'}</span><b>${fmt(Number(s.tokens))}</b></div>`).join('')}
    <p>以上为全部日期的本机用量，按上海自然日统计。${harness?.unquantifiedResponses?`Harness 有 ${Number(harness.unquantifiedResponses)} 条回复缺少用量，未计入。`:''}</p>
    <p>${geminiTokens?`Gemini 已计入 ${fmt(geminiTokens)} tokens。Antigravity 的型号按本机记录识别。`:'暂无可识别的 Gemini 用量。'} 网页对话、远端或独立 API 若无本机用量记录，无法统计。</p>`;
}
window.refreshTokenUsage=(next,status={})=>{
  if(!next||!Array.isArray(next.daily)||!Array.isArray(next.modelTotals))return false;
  const allSelected=state.lines.size===LINE_ORDER.length;
  const rawSelection=[...state.lines].flatMap(id=>LINE_META[id].members);
  const {metadata={},kpi={}}=next;
  Object.assign(D,next,{metadata,kpi});window.TOKEN_DATA=D;
  indexModels();
  state.lines=new Set(state.solo?byFamily(state.solo):allSelected?LINE_ORDER:rawSelection.map(m=>modelToId[m]).filter(Boolean));
  allDates.splice(0,allDates.length,...D.daily.map(d=>d.date));
  updatePeriod();render();renderUsageFreshness(status);
};
updatePeriod();render();renderUsageFreshness();
if(darkMode)darkMode.addEventListener('change',()=>{renderTrend(summary);renderRanking(summary);});
function closePopups(){
  for(const b of document.querySelectorAll('button[aria-controls]')){
    const panel=el(b.getAttribute('aria-controls'));
    if(panel.hidden)continue;
    panel.hidden=true;b.setAttribute('aria-expanded','false');
  }
}
for(const b of document.querySelectorAll('button[aria-controls]')){
  b.onclick=()=>{
    const panel=el(b.getAttribute('aria-controls')),open=panel.hidden;
    closePopups();
    if(!open)return;
    panel.hidden=false;b.setAttribute('aria-expanded','true');
    if(panel.id==='filters'){el('query').value='';renderChips();el('query').focus();el('chips').scrollTop=0;}
  };
}
document.addEventListener('mousedown',e=>{if(!e.target.closest('.anchor'))closePopups();});
document.addEventListener('keydown',e=>{if(e.key==='Escape')closePopups();});
el('selSummary').onclick=()=>el('chipFold').click();
el('filterDone').onclick=closePopups;
