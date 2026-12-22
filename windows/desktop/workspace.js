'use strict';
(() => {
  const local = 'Asia/Shanghai';
  const prefs = el('preferences');
  const fields = document.querySelectorAll('[data-set]');
  const commands = document.querySelectorAll('[data-act]');
  const offset = el('islandOffset');
  const toast = el('notice');
  const clocks = new Map();
  let snapshot = null, lastUsageKey, lastHistoryKey, lastPets, toastTimer;
  let pending = false, lastDay = shanghaiToday(), offsetEditing = false;

  function notice(text) {
    if (!text) return;
    clearTimeout(toastTimer);
    (prefs.open ? prefs : document.body).append(toast);
    toast.textContent = text;
    toast.hidden = false;
    toastTimer = setTimeout(() => { toast.hidden = true; }, 5000);
  }

  function timeFormatter(zone) {
    if (!zone) return null;
    if (!clocks.has(zone)) {
      try {
        clocks.set(zone, new Intl.DateTimeFormat('en-US', {
          timeZone:zone, month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',
          second:'2-digit',hourCycle:'h23',timeZoneName:'shortOffset'
        }));
      } catch { return null; }
    }
    return clocks.get(zone);
  }
  function clockParts(zone, now) {
    const formatter = timeFormatter(zone);
    if (!formatter) return null;
    return Object.fromEntries(formatter.formatToParts(now).map(p => [p.type,p.value]));
  }
  function durationLabel(timestamp) {
    if (!(timestamp > 0)) return '';
    const secs = Math.max(0, Math.ceil((timestamp - Date.now()) / 1000));
    return secs < 60 ? secs + ' 秒' : Math.floor(secs/60) + ' 分 ' + secs%60 + ' 秒';
  }
  function stamp(number, zone, date=false) {
    const at = new Date(number || 0);
    if (!number || !Number.isFinite(at.getTime())) return '';
    const p = clockParts(zone, at);
    return p ? (date?p.month+'/'+p.day+' ':'')+p.hour+':'+p.minute+':'+p.second : '';
  }
  function setClock(card, name, now, hint) {
    const p = clockParts(name,now);
    const night = !!p && (+p.hour < 6 || +p.hour >= 19);
    const signature = name + '-' + night;
    if (signature !== card.dataset.signature) {
      card.querySelector('.art').innerHTML = skyline(name,night);
      card.dataset.signature = signature;
    }
    card.classList.toggle('dim',night || darkMode?.matches);
    card.title = [name,hint].filter(Boolean).join(' · ');
    card.querySelector('h2 span').textContent = cityName(name);
    card.querySelector('h2 small').textContent = p ? p.timeZoneName.replace('GMT','UTC') : '';
    card.querySelector('time').textContent = p ? p.hour+':'+p.minute : '--:--';
    card.querySelector('.digits span').textContent = p ? ':'+p.second : '';
    card.querySelector('p').textContent = p ? +p.month+' 月 '+ +p.day+' 日' : hint;
  }
  function updateClock() {
    const state = snapshot || {};
    const zone = state.zone || {}, clock = state.settings?.clock || local;
    const now = new Date();
    const hint = !zone.zone ? zone.error?'出口未确认':'等待检查' : zone.verified!==true?'仅供参考':'代理出口时区';
    setClock(el('exitCard'),zone.zone,now,hint);
    setClock(el('homeCard'),clock,now,'可在设置中调整本地时钟');
    const last = stamp(zone.checkedAt,clock,true);
    const due = !state.busy?.zone && durationLabel(state.nextZone);
    el('zoneAge').textContent = state.busy?.zone ? '检查出口中' : due ? due+'后检查' : last ? '检查 '+last.slice(-8) : '等待检查';
    el('zoneAge').title = last ? '上次检查 '+last+' · '+clock : '定时检查代理出口';
    el('usageAge').title = [state.status?.message,state.data?.metadata?.refreshedAt ? stamp(state.data.metadata.refreshedAt,local,true)+' 上海时间' : '',
      state.nextUsage && !state.busy?.usage ? durationLabel(state.nextUsage)+'后采集' : ''].filter(Boolean).join('\n');
    const day = shanghaiToday();
    if (day !== lastDay) { lastDay = day; updatePeriod(); render(); }
  }

  function renderHeader(zone, settings, busy, data, status) {
    const healthy = !!zone.zone && !zone.error && zone.verified === true;
    const label = zone.error ? (zone.zone && !zone.verified ? '仅供参考' : zone.zone ? '跟随异常' : '检查失败') :
      healthy ? (settings.auto ? '出口已验证' : '只读模式') : '等待检查';
    el('healthText').textContent = busy.zone && !zone.zone ? '正在检查' : label;
    el('health').className = zone.error ? 'warn' : healthy ? 'ok' : '';
    el('health').title = [zone.error,zone.detail,'查看出口详情'].filter(Boolean).join('\n');
    el('copyIP').hidden = !zone.ip;
    el('copyIP').querySelector('span').textContent = zone.ip || '';
    el('copyIP').title = '复制出口 IP  '+(zone.ip||'');
    const updated = stamp(data?.metadata?.refreshedAt,local);
    const failed = status.state === 'failed';
    el('usageAge').textContent = busy.usage ? '用量采集中' : failed ? '用量更新失败' : updated ? '用量 '+updated : '等待用量';
    el('usageAge').classList.toggle('warn', failed);
    const refreshing = busy.zone || busy.usage;
    el('refreshAll').disabled = !!refreshing;
    el('refreshAll').querySelector('span').textContent = refreshing ? '刷新中' : '全部刷新';
  }

  function showHistory(zone, clock) {
    const entries = zone.history || [];
    const key = JSON.stringify([entries,clock]);
    if (key === lastHistoryKey) return;
    lastHistoryKey = key;
    const list = el('historyList');
    list.replaceChildren(...entries.map(({at,text})=>{
      const item = document.createElement('li'), time = document.createElement('time');
      time.textContent = stamp(at,clock,true);
      item.append(time,document.createTextNode(text));
      return item;
    }));
    if (!entries.length) list.textContent = '暂无检查记录';
  }
  function updatePreview(value) {
    el('offsetText').textContent = (value > 0 ? '+' : '') + value;
    el('islandPreview').style.left = (50 + value/12)+'%';
  }
  let previewTimer, previewing;
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
  function resetPreview() {
    clearTimeout(previewTimer);
    if (previewing) previewing.src = previewing.dataset.rest;
    previewing = null;
    el('castHint').textContent = snapshot.settings.pet === 'random'
      ? '随机出场时，14 只小动物和一个笑脸每轮各出现一次。'
      : '点击图标可更换样式，在上方下拉框可切回随机出场。';
  }
  function castButton({id,name}) {
    const button = document.createElement('button');
    const image = document.createElement('img');
    const daylight = id === 'daylight';
    const file = n => '../icons/'+ (daylight ? (n > 1 ? 'night':'day') : id+'-0-'+n) +'.png';
    image.alt = name;
    image.dataset.rest = file(0);
    image.src = file(0);
    button.dataset.pet = id;
    button.title = name;
    button.append(image);
    button.onmouseenter = button.onfocus = () => {
      resetPreview();
      previewing = image;
      el('castHint').textContent = name + (snapshot.settings.pet===id?' · 当前样式':' · 点击固定');
      if (reducedMotion.matches || snapshot.settings.gentle) return;
      const steps = [[1,150],[0,230],[2,210],[3,180],[4,620],[3,180],[2,180],[0,0]];
      function frame(index) {
        const [pose,delay] = steps[index];
        image.src = file(pose);
        if (delay) previewTimer = setTimeout(()=>frame(index+1),delay);
      }
      frame(0);
    };
    button.onmouseleave = button.onblur = resetPreview;
    button.onclick = () => {
      if (snapshot.settings.pet !== id) perform('settings',{pet:id});
    };
    return button;
  }
  function renderPreferences(zone, settings, busy, data, status, force=false) {
    const pets = snapshot.pets || [];
    const key = JSON.stringify(pets);
    if (key !== lastPets) {
      lastPets = key;
      el('pet').replaceChildren(...pets.map(({name,id})=>new Option(name,id)));
      el('cast').replaceChildren(...pets.filter(p=>p.id!=='random' && /^[a-zA-Z]+$/.test(p.id)).map(castButton));
    }
    for (const button of el('cast').children) {
      button.disabled=pending;
      button.setAttribute('aria-pressed',button.dataset.pet===settings.pet);
    }
    if (!previewing || pending) resetPreview();
    for (const field of fields) {
      if (field.type === 'checkbox') field.checked = !!settings[field.dataset.set];
      else field.value = settings[field.dataset.set];
      field.disabled = pending || (field.id === 'gentle' && settings.pet === 'daylight');
    }
    for (const name of ['port','interval']) {
      const input = el(name);
      if (force || !input.dataset.editing) input.value = settings[name];
      input.disabled = pending;
      input.form.querySelector('button').disabled = pending || Number(input.value) === settings[name];
    }
    offset.disabled = el('recenter').disabled = !settings.island || pending;
    if (!offsetEditing || force) {
      offset.value = settings.islandOffset || 0;
      updatePreview(+offset.value);
    }
    el('islandPreview').style.opacity = settings.island ? 1 : .25;
    el('route').textContent = [zone.country,zone.zone].filter(Boolean).join(' · ') || (zone.error?'未确认':'等待确认');
    el('zoneMessage').textContent = [zone.error,zone.detail].filter(Boolean).join(' ');
    el('zoneMessage').classList.toggle('warn',!!zone.error);
    el('systemName').textContent = (zone.system ? '当前系统时区为 '+zone.system : '尚未读取 Windows 系统时区')+(zone.original?'，可还原至 '+zone.original:'');
    el('usageMessage').textContent = status.state==='failed'?status.message||'用量采集失败。':(data?.daily?.length?'':'暂无本机用量记录。');
    el('usageMessage').classList.toggle('warn',status.state==='failed');
    for (const btn of commands) {
      const action = btn.dataset.act;
      btn.disabled = !!(pending || (action==='refreshUsage'?busy.usage:busy.zone) ||
        (action==='restore' && !zone.canRestore) || (action==='terminal' && (!zone.zone || zone.verified!==true)));
    }
    showHistory(zone,settings.clock);
  }
  function accept(next) {
    snapshot = next;
    const zone = next.zone || {}, settings = next.settings || {}, busy = next.busy || {}, data = next.data;
    const status = busy.usage ? {state:'refreshing'} : next.status || {};
    const key = [data?.metadata?.refreshedAt,data?.daily?.length,data?.kpi?.totalTokens,next.status?.finishedAt].join('|');
    if (data?.daily && key !== lastUsageKey) {
      window.refreshTokenUsage(data,status);
      lastUsageKey=key;
    } else renderUsageFreshness(status);
    const message = status.state==='failed' ? status.message : '';
    if (!data?.daily?.length && message) el('blankHint').textContent = message;
    renderHeader(zone,settings,busy,data,status);
    renderPreferences(zone,settings,busy,data,status);
    updateClock();
  }
  async function perform(name,payload) {
    const saving = name === 'settings';
    if (saving && pending) return;
    if (saving && snapshot) { pending = true; accept(snapshot); }
    try {
      const result = await window.tz.action(name,payload);
      if (result?.error) notice(result.error);
      else if (result?.ok && saving) notice('设置已保存');
      else if (result?.ok && name === 'restore') notice('已还原原时区');
    } catch(error) { notice(error.message || '操作失败，请重试'); }
    finally {
      if (saving) pending = false;
      await sync();
      if (saving && snapshot) accept(snapshot);
    }
  }

  function openTab(id) {
    document.querySelectorAll('[data-tab]').forEach(btn=>btn.setAttribute('aria-pressed',btn.dataset.tab===id));
    document.querySelectorAll('.tab').forEach(panel=>{panel.hidden=panel.id!==id;});
    prefs.scrollTop=0;
  }
  function settings() {
    if (!snapshot || prefs.open) return;
    closePopups();
    openTab('general');
    prefs.showModal();
  }
  const zones = [...new Set([...Object.keys(cityNames),...Intl.supportedValuesOf('timeZone')])];
  el('clock').replaceChildren(...zones.filter(id=>id!=='Etc/UTC').map(id=>new Option(cityNames[id] && id!=='UTC' ? cityNames[id]+' · '+id : id,id)));
  for (const field of fields) field.onchange = () => perform('settings',{[field.id]:field.type==='checkbox'?field.checked:field.value});
  for (const button of commands) button.onclick = () => perform(button.dataset.act);
  for (const button of document.querySelectorAll('[data-tab]')) button.onclick = () => openTab(button.dataset.tab);
  for (const form of document.querySelectorAll('[data-numeric]')) {
    const name = form.dataset.numeric, input = el(name);
    input.oninput = () => {
      input.dataset.editing='true';
      form.querySelector('button').disabled = !input.validity.valid || +input.value === snapshot.settings[name];
    };
    form.onsubmit = event => {
      event.preventDefault();
      if (!form.reportValidity()) return;
      delete input.dataset.editing;
      perform('settings',{[name]:input.valueAsNumber});
    };
  }
  offset.oninput = () => { offsetEditing=true; updatePreview(+offset.value); };
  offset.onchange = () => { offsetEditing=false; perform('settings',{islandOffset:+offset.value}); };
  el('recenter').onclick = () => perform('settings',{islandOffset:0});
  el('settings').onclick = el('health').onclick = settings;
  el('done').onclick = () => prefs.close();
  prefs.onclose = () => {
    resetPreview();
    for (const key of ['port','interval']) delete el(key).dataset.editing;
    offsetEditing=false;
    if (snapshot) accept(snapshot);
  };
  prefs.addEventListener('click', event => {
    if (event.target !== prefs) return;
    const b = prefs.getBoundingClientRect();
    if (event.clientX < b.left || event.clientX > b.right || event.clientY < b.top || event.clientY > b.bottom) prefs.close();
  });
  el('copyIP').onclick = async () => {
    const ip=snapshot?.zone?.ip;
    if (!ip) return;
    try {
      const result = await window.tz.action('copyIP');
      notice(result.ok ? '已复制出口 IP' : result.error || '复制失败');
    } catch { notice('复制失败，请重试'); }
  };
  el('refreshAll').onclick = () => perform('refresh');
  document.addEventListener('keydown', event => {
    if (event.ctrlKey && !event.altKey && !event.shiftKey && !event.repeat) {
      if (event.key === ',') { event.preventDefault(); settings(); }
      if (event.key.toLowerCase() === 'r') { event.preventDefault(); el('refreshAll').click(); }
    }
  });
  const sync = watchState(accept,notice);
  darkMode?.addEventListener('change',updateClock);
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)updateClock();});
  (function tick(){
    if (!document.hidden) updateClock();
    setTimeout(tick,1020-Date.now()%1000);
  })();
})();
