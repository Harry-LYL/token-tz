'use strict';
// Both views receive the same snapshot. Ignore delayed get() responses when
// a newer push has already arrived.
window.watchState = (apply, onError) => {
  let epoch = 0;
  const accept = state => { epoch++; apply(state); };
  const sync = async () => {
    const ticket = ++epoch;
    try {
      const state = await window.tz.get();
      if (ticket === epoch) accept(state);
    } catch (error) {
      onError?.(error.message);
    }
  };
  window.tz.onState(accept);
  sync();
  return sync;
};
window.cityNames = {
  'Asia/Singapore':'新加坡','Asia/Shanghai':'上海','Asia/Tokyo':'东京','Asia/Seoul':'首尔',
  'Asia/Taipei':'台北','Asia/Hong_Kong':'香港','Asia/Bangkok':'曼谷','Asia/Kuala_Lumpur':'吉隆坡',
  'America/New_York':'纽约','America/Los_Angeles':'洛杉矶','America/Chicago':'芝加哥',
  'America/Vancouver':'温哥华','America/Toronto':'多伦多','Europe/London':'伦敦',
  'Europe/Paris':'巴黎','Europe/Berlin':'柏林','Australia/Sydney':'悉尼','Etc/UTC':'UTC',
  'Asia/Dubai':'迪拜','Pacific/Auckland':'奥克兰','Asia/Macau':'澳门','America/Denver':'丹佛',
  'Europe/Moscow':'莫斯科','Europe/Rome':'罗马','Europe/Madrid':'马德里','Europe/Zurich':'苏黎世',
  'Asia/Manila':'马尼拉','Asia/Kolkata':'加尔各答','Asia/Calcutta':'加尔各答','UTC':'UTC'
};
window.cityName = name => cityNames[name] || name?.split('/').at(-1).replace(/_/g,' ') || '—';
window.compactTokens = n => n >= 1e9 ? (n / 1e9).toFixed(2) + 'B' : n >= 1e6 ? (n / 1e6).toFixed(1) + 'M' : n >= 1e3 ? (n / 1e3).toFixed(1) + 'K' : String(n);
