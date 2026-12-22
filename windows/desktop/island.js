'use strict';
const el=id=>document.getElementById(id);
const bRefresh=el('bRefresh'), bOpen=el('bOpen'), bClose=el('bClose');
const fmt=compactTokens;
const chinaDay=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Shanghai',year:'numeric',month:'2-digit',day:'2-digit'});
const timeFormat=zone=>new Intl.DateTimeFormat('en-GB',{timeZone:zone,hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
const chinaTime=timeFormat('Asia/Shanghai');
let retryTimer, chart, dayShown, refreshState, freshLabel='等待读取';

function renderStatus(status={}) {
  clearTimeout(retryTimer);
  refreshState=status?.state;
  const busy=refreshState==='refreshing', failed=refreshState==='failed';
  bRefresh.disabled=busy;
  bRefresh.title=busy?'刷新中…':failed?'重试刷新':'更新用量并检查出口';
  bRefresh.setAttribute('aria-label',busy?'刷新中':failed?'重试刷新':'全部刷新');
  el('date').textContent=failed?'刷新失败 · '+freshLabel:freshLabel;
  el('date').className=failed?'failed':'';
  if(busy) {
    const started=Number(status.startedAt)*1000 || Date.now();
    retryTimer=setTimeout(()=>renderStatus({state:'failed'}),Math.max(0,started+300000-Date.now()));
  }
}
bRefresh.onclick = async () => {
  renderStatus({state:'refreshing'});
  try {
    const res = await window.tz.action('refresh');
    if (res?.ok === false) renderStatus({state:'failed'});
    else syncIsland();
  } catch { renderStatus({state:'failed'}); }
};
bOpen.onclick = () => window.tz.action('open');
bClose.onclick = () => window.tz.action('hideIsland');
document.addEventListener('keydown', event => { if (event.key === 'Escape') bClose.click(); });

function drawChart(dates,values) {
  el('range').textContent=dates[0].slice(5).replace('-','/')+' – '+dates.at(-1).slice(5).replace('-','/')+'  ·  上海时间';
  if(!window.echarts) { el('c').textContent='图表暂不可用'; return; }
  if(!chart) chart=echarts.init(el('c'));
  const palette=getComputedStyle(document.body);
  const color=key=>palette.getPropertyValue('--'+key).trim();
  const axis={color:color('axis'),fontSize:10,fontFamily:'Segoe UI, sans-serif'};
  const gradient={type:'linear',x:0,y:0,x2:0,y2:1,colorStops:[{offset:0,color:color('bar')},{offset:1,color:color('base')}]};
  const empty=!values.some(Boolean);
  chart.setOption({
    animation:false,grid:{left:1,right:1,top:7,bottom:1,containLabel:true},
    xAxis:{type:'category',data:dates,axisLine:{lineStyle:{color:color('line')}},axisTick:{show:false},
      axisLabel:{...axis,margin:7,interval:0,formatter:date=>date.slice(8)}},
    yAxis:{type:'value',min:0,minInterval:1,splitNumber:3,splitLine:{lineStyle:{color:color('line'),type:'dashed'}},
      axisLabel:{...axis,show:!empty,formatter:n=>fmt(n).replace(/\.0+(?=[KMB]$)/,'')}},
    tooltip:{trigger:'axis',confine:true,transitionDuration:0,axisPointer:{type:'shadow',shadowStyle:{color:color('tint')}},
      backgroundColor:color('tooltip'),borderColor:color('line'),textStyle:{color:color('ink'),fontSize:11},
      valueFormatter:v=>v.toLocaleString('zh-CN')+' tokens'},
    graphic:empty?[{type:'text',left:'center',top:'33%',style:{text:'近 14 天暂无用量',fill:color('muted'),fontSize:12}}]:[],
    series:[{type:'bar',data:values,barMaxWidth:16,itemStyle:{borderRadius:[4,4,0,0],color:p=>p.dataIndex===13?color('today'):gradient}}]
  },true);
}
function showUsage(data,now) {
  const today=chinaDay.format(now), month=today.slice(0,7);
  dayShown=today;
  const sums=new Map();
  let monthly=0, total=0, latest='';
  for(const row of data.daily) {
    const date=row?.date;
    if(typeof date!=='string' || !/^\d{4}-\d\d-\d\d$/.test(date)) continue;
    const value=Object.values(row.models || {}).reduce((sum,n)=>sum+(Number.isFinite(n)?n:0),0);
    sums.set(date,(sums.get(date)||0)+value);
    if(date.startsWith(month) && date<=today) monthly+=value;
    if(date>latest) latest=date;
    total+=value;
  }
  const historical=data.kpi?.totalTokens;
  for(const [id,n] of [['vToday',sums.get(today)||0],['vMonth',monthly],['vTotal',Number.isFinite(historical)?historical:total]]) {
    el(id).textContent=data.daily.length?fmt(n):'—';
    el(id).title=data.daily.length?n.toLocaleString('zh-CN')+' tokens':'暂无本机记录';
  }
  const stamp=new Date(data.metadata?.refreshedAt || '');
  freshLabel=!data.daily.length?'暂无本机记录':Number.isFinite(stamp.getTime())
    ?chinaDay.format(stamp).slice(5).replace('-','/')+' '+chinaTime.format(stamp)+' 更新'
    :latest?'截至 '+latest.slice(5).replace('-','/'):'暂无数据';
  el('date').textContent=refreshState==='failed'?'刷新失败 · '+freshLabel:freshLabel;

  // 以首尔、纽约等任意出口打开，横轴都按上海当日往前数 13 个自然日。
  const end=Date.parse(today+'T00:00:00Z');
  const dates=Array.from({length:14},(_,i)=>new Date(end-(13-i)*86400000).toISOString().slice(0,10));
  drawChart(dates,dates.map(date=>sums.get(date)||0));
}
window.refreshTokenUsage=(data,status={})=>{
  if(Array.isArray(data?.daily)) {
    window.TOKEN_DATA=data;
    showUsage(data,new Date());
  }
  renderStatus(status);
};

let zones=[];
function readZone(key,id) {
  let formatter=null;
  if(typeof id==='string' && id.trim()) {
    try { formatter=timeFormat(id); } catch {}
  }
  const name=formatter?cityName(id):'—';
  el(key+'City').textContent=name;
  el(key+'City').title=formatter?id:'尚未读取时区';
  return {field:el(key+'Time'),formatter};
}
function showTime(now) {
  for(const {field,formatter} of zones) field.textContent=formatter?formatter.format(now):'--:--';
}
window.updateTimeZones=info=>{
  zones=[readZone('app',info?.app),readZone('clock',info?.clock)];
  const complete=zones.every(z=>z.formatter);
  const label=typeof info?.health==='string'?info.health.trim():'';
  const ok=complete && info?.ok===true;
  el('health').className='health'+(ok?' ok':info?' warn':'');
  el('healthText').textContent=!info?'时区未连接':!complete && info.ok?'时区待确认':label || (ok?'同步正常':'待检查');
  el('health').title=el('healthText').textContent;
  showTime(new Date());
};

function tick() {
  const now=new Date();
  showTime(now);
  if(dayShown!==chinaDay.format(now) && Array.isArray(window.TOKEN_DATA?.daily)) showUsage(window.TOKEN_DATA,now);
}
function scheduleMinute() {
  tick();
  setTimeout(scheduleMinute,60025-Date.now()%60000);
}
document.addEventListener('visibilitychange',()=>{if(!document.hidden) tick();});
window.matchMedia?.('(prefers-color-scheme: dark)').addEventListener('change',()=>{
  if(Array.isArray(window.TOKEN_DATA?.daily)) showUsage(window.TOKEN_DATA,new Date());
});
const syncIsland=watchState(({zone={},settings={},busy={},status={},data})=>{
  const collecting = busy.usage || status?.state === 'refreshing';
  const refreshing = busy.zone || collecting;
  const payload = data?.daily ? data : {daily:[]};
  window.refreshTokenUsage(payload,refreshing?{state:'refreshing'}:status||{});
  if (!payload.daily.length) {
    el('date').textContent = collecting ? '用量采集中' : status?.state === 'failed' ? '采集失败' : '暂无本机记录';
  }
  if (status?.state === 'failed') el('date').title=status.message || '用量更新失败';
  else el('date').removeAttribute('title');
  const ok = !zone.error && zone.verified === true;
  const health = busy.zone ? '检查中' : zone.error ? (zone.zone?(zone.verified?'跟随异常':'仅供参考'):'检查失败') : ok ? '出口已验证' : '等待检查';
  window.updateTimeZones({app:zone.zone,clock:settings.clock||'Asia/Shanghai',health,ok});
  el('health').title = zone.error || zone.detail || health;
});
window.addEventListener('resize',()=>chart?.resize());
scheduleMinute();
