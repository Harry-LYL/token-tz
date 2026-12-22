'use strict';
const badge = document.querySelector('b');
const clock = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Shanghai' });
let rows;
function updatePill() {
  if (!rows?.length) { badge.textContent = '—'; return; }
  const day = clock.format(new Date());
  const item = rows.find(row => row.date === day);
  const sum = Object.values(item?.models || {}).reduce((a,b) => a + b, 0);
  badge.textContent = compactTokens(sum);
}
watchState(state => {
  rows = state.data?.daily;
  updatePill();
});
document.addEventListener('visibilitychange', updatePill);
document.querySelector('button').onclick = () => window.tz.action('showIsland');
