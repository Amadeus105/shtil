import { start, call } from './core.js';
import filters from './filters.js';
import { icon, spaceIcons } from './icons.js';
import { horizon } from './art.js';
import { page as makePage, esc, siteOf, siteColor, letter, samples } from './sites.js';

const $ = (id) => document.getElementById(id);
const phone = $('phone'), front = $('front'), pages = $('pages'), stage = $('stage');
const KEY = 'shtil-state-1';
let view, sheetView = null, glanceUrl = null, zoom = 1, small = false, loading = 0;

/* ---------- Ядро ---------- */
let saving;
function save() {
  clearTimeout(saving);
  saving = setTimeout(() => {
    try { localStorage.setItem(KEY, JSON.stringify(call({ do: 'export' }).data)); } catch { /* без памяти тоже работаем */ }
  }, 300);
}
function send(command, quiet) {
  const reply = call(command);
  if (reply.view) view = reply.view;
  if (!reply.ok && !quiet) toast(reply.error);
  save();
  return reply;
}
/** Команда и перерисовка. */
function act(command) {
  const reply = send(command);
  render();
  return reply;
}
const space = () => view.spaces.find((s) => s.id === view.space);
const orderOf = (s) => [...s.essentials, ...s.pinned, ...s.tabs];
const tabById = (id) => view.spaces.flatMap(orderOf).find((t) => t.id === id);

/* ---------- Страницы ---------- */
const loaded = new Map(); // вкладка → { url, el, blocked, y }

/** Рисует страницу и спрашивает у ядра, какие её запросы пропустить. */
function build(url) {
  const data = makePage(url), el = document.createElement('div');
  el.className = 'page';
  el.innerHTML = data.html;
  const slots = [...el.querySelectorAll('[data-req]')];
  const requests = [...data.requests, ...slots.map((s) => ({ url: s.dataset.req, kind: s.dataset.kind }))];
  const { blocked, hidden } = call({ do: 'check', page: url, requests }).data;
  slots.forEach((s, i) => s.classList.toggle('gone', blocked[data.requests.length + i]));
  hidden.forEach((selector) => el.querySelectorAll(selector).forEach((n) => n.classList.add('gone')));
  return { url, el, title: data.title, blocked: requests.filter((_, i) => blocked[i]).map((r) => r.url), y: 0 };
}

function load(tab) {
  let entry = loaded.get(tab.id);
  if (!entry || entry.url !== tab.url) {
    entry = build(tab.url);
    entry.el.addEventListener('scroll', () => onScroll(entry), { passive: true });
    loaded.set(tab.id, entry);
    loading = tab.id;
    setTimeout(() => { if (loading === tab.id) loading = 0; }, 600);
    send({ do: 'commit', tab: tab.id, url: tab.url, title: entry.title }, true);
  }
  return entry;
}

function onScroll(entry) {
  if (!entry.el.isConnected || entry.el.closest('.shot')) return;
  const y = entry.el.scrollTop, down = y - entry.y;
  entry.y = y;
  const end = y + entry.el.clientHeight >= entry.el.scrollHeight - 30;
  if (y < 40 || down < -6) setSmall(false);
  else if (down > 4 && !end) setSmall(true);
}
function setSmall(on) {
  if (small === on) return;
  small = on;
  front.classList.toggle('small', on);
}

const hello = () => {
  const h = new Date().getHours();
  return h < 5 ? 'Тихой ночи' : h < 12 ? 'Доброе утро' : h < 18 ? 'Добрый день' : 'Добрый вечер';
};
function startPage(s = space()) {
  const el = document.createElement('div');
  el.className = 'page start';
  const open = new Set(orderOf(s).map((t) => t.url));
  const recent = s.private ? [] : samples.filter((u) => !open.has(u)).slice(0, 2);
  el.innerHTML = `${horizon()}<div class="hello"><h1>${s.private ? 'Приватно' : hello()}</h1><p>${s.private ? 'История и вкладки отсюда не сохраняются.' : `${esc(s.name)}. Нажмите на строку внизу, чтобы начать.`}</p>
    <div class="recent">${recent.map((u) => `<a role="link" tabindex="0" data-url="${u}">${tile(new URL(u).hostname)}<b>${esc(makePage(u).title)}</b></a>`).join('')}</div></div>`;
  return el;
}
const slotFor = (tab) => {
  const slot = document.createElement('div');
  slot.className = 'slot';
  slot.append(tab ? load(tab).el : startPage());
  return slot;
};
const settle = (tab) => { if (tab) { const e = loaded.get(tab.id); e.el.scrollTop = e.y; } };

function renderPages() {
  const tab = view.active;
  const slot = slotFor(tab);
  pages.replaceChildren(slot);
  settle(tab);
}

/* ---------- Отрисовка ---------- */
const tile = (host, title) => `<span class="tile" style="--c:${siteColor(host)}">${esc(letter(title, host))}</span>`;
const siteName = (tab) => siteOf(tab.host)?.name || tab.host;

function render() {
  const s = space();
  stage.style.setProperty('--h', s.hue);
  stage.classList.toggle('private', s.private);
  const alive = new Set(view.spaces.flatMap(orderOf).map((t) => t.id));
  for (const id of loaded.keys()) if (!alive.has(id)) loaded.delete(id);
  if (phone.dataset.open !== 'deck') renderPages();
  renderBar();
  renderSide();
  if (phone.dataset.open === 'deck') renderDeck();
}

function renderBar() {
  const tab = view.active, entry = tab && loaded.get(tab.id);
  const count = entry?.blocked.length;
  $('bar').innerHTML = `<button class="round" data-act="side" aria-label="Пространства и вкладки">${icon('side')}</button>
    ${tab?.back ? `<button class="round" data-act="back" aria-label="Назад">${icon('back')}</button>` : ''}
    <button class="pill" id="pill" data-act="ask" aria-label="${tab ? `Адрес: ${esc(tab.host)}` : 'Поиск или адрес'}">${tab
      ? `<b>${esc(siteName(tab))}</b>${count ? `<span class="count" title="Заблокировано">${icon('shield', 15)}${count}</span>` : ''}`
      : `${icon('search', 18)}<b>Поиск или адрес</b>`}${tab && loading === tab.id ? '<i></i>' : ''}</button>
    <button class="round" data-act="${tab ? 'more' : 'deck'}" aria-label="${tab ? 'Действия' : 'Все вкладки'}">${icon(tab ? 'more' : 'copy')}</button>`;
}

const row = (t, active) => `<div class="row ${t.id === active ? 'on' : ''}"><button data-act="pick" data-tab="${t.id}">${tile(t.host, t.title)}<span>${esc(t.title)}</span></button>${
  t.kind === 'pinned' ? (t.away ? `<button class="round" data-act="home" data-tab="${t.id}" aria-label="Вернуть на закреплённый адрес">${icon('undo', 18)}</button>` : '')
    : `<button class="round" data-act="close" data-tab="${t.id}" aria-label="Закрыть «${esc(t.title)}»">${icon('close', 18)}</button>`}</div>`;

function renderSide() {
  const side = $('side');
  if (!side.firstChild) {
    side.innerHTML = `<button class="field" data-act="new">${icon('search', 20)}Поиск или адрес</button><div id="pager"></div><div id="spaces"></div>`;
    $('pager').addEventListener('scroll', onPager, { passive: true });
  }
  const pager = $('pager'), tops = new Map([...pager.children].map((c) => [c.dataset.space, c.scrollTop]));
  const left = pager.scrollLeft;
  pager.innerHTML = view.spaces.map((s) => `<div class="rows" data-space="${s.id}">
    <div class="head"><h2>${esc(s.name)}</h2><button class="round" data-act="space-edit" data-space="${s.id}" aria-label="Настроить пространство">${icon('edit', 20)}</button></div>
    ${s.essentials.length ? `<div class="big">${s.essentials.map((t) => `<button class="${t.id === s.active ? 'on' : ''}" data-act="pick" data-tab="${t.id}" aria-label="${esc(t.title)}">${tile(t.host, t.title)}</button>`).join('')}</div>` : ''}
    ${s.pinned.map((t) => row(t, s.active)).join('')}
    <div class="sub"><span>Вкладки</span>${s.tabs.length > 1 ? '<button class="text" data-act="close-all">Закрыть все</button>' : ''}</div>
    ${s.tabs.map((t) => row(t, s.active)).join('') || '<p class="empty">Здесь пока тихо.</p>'}</div>`).join('');
  for (const c of pager.children) c.scrollTop = tops.get(c.dataset.space) || 0;
  pager.scrollLeft = left;
  $('spaces').innerHTML = `${view.spaces.map((s) => `<button class="round ${s.id === view.space ? 'on' : ''}" data-act="space" data-space="${s.id}" aria-label="${esc(s.name)}">${icon(s.icon)}</button>`).join('')}
    <button class="round" data-act="space-new" aria-label="Новое пространство">${icon('plus')}</button><button class="round" data-act="settings" style="margin-left:auto" aria-label="Настройки">${icon('gear')}</button>`;
  aim(false);
}
/** Прокручивает панель к текущему пространству. */
function aim(smooth) {
  const pager = $('pager'), left = view.spaces.findIndex((s) => s.id === view.space) * pager.clientWidth;
  if (Math.abs(pager.scrollLeft - left) > 2) pager.scrollTo({ left, behavior: smooth ? 'smooth' : 'instant' });
}
let paging;
function onPager() {
  clearTimeout(paging);
  paging = setTimeout(() => {
    const pager = $('pager');
    if (phone.dataset.open !== 'side' || !pager.clientWidth) return;
    const s = view.spaces[Math.round(pager.scrollLeft / pager.clientWidth)];
    if (s && s.id !== view.space) act({ do: 'space_go', space: s.id });
  }, 110);
}

function renderDeck() {
  const s = space(), tabs = orderOf(s), deck = $('deck');
  const top = deck.querySelector('.grid')?.scrollTop || 0;
  deck.innerHTML = `<h2>${esc(s.name)}</h2><div class="grid">${tabs.map((t) => `<div class="thumb ${t.id === s.active ? 'on' : ''}" data-tab="${t.id}">
    <button data-act="pick" data-tab="${t.id}" aria-label="${esc(t.title)}"><span class="shot"><div></div></span><span class="name">${t.kind === 'normal' ? '' : icon(t.kind === 'pinned' ? 'pin' : 'star', 15)}<span>${esc(t.title)}</span></span></button>
    ${t.kind === 'normal' ? `<button class="x" data-act="close" data-tab="${t.id}" aria-label="Закрыть «${esc(t.title)}»"><span>${icon('close', 16)}</span></button>` : ''}</div>`).join('') || '<p class="empty">Вкладок нет.</p>'}</div>
    <div class="foot"><button class="round" data-act="reopen" aria-label="Вернуть закрытую вкладку" ${view.closed.length ? '' : 'disabled style="opacity:.35"'}>${icon('undo')}</button><button class="main" data-act="new" aria-label="Новая вкладка">${icon('plus', 26)}</button><button class="text" data-act="shut">Готово</button></div>`;
  for (const thumb of deck.querySelectorAll('.thumb')) {
    const shot = thumb.querySelector('.shot'), copy = load(tabById(+thumb.dataset.tab)).el.cloneNode(true);
    copy.querySelectorAll('[tabindex]').forEach((n) => n.removeAttribute('tabindex'));
    copy.inert = true;
    shot.firstChild.append(copy);
    shot.style.setProperty('--s', shot.clientWidth / 376);
  }
  deck.querySelector('.grid').scrollTop = top;
}

/* ---------- Слои ---------- */
function open(name) {
  phone.dataset.open = name;
  if (name) setSmall(false);
  if (name === 'deck') renderDeck();
  if (name !== 'glance') glanceUrl = null;
}
function shut() {
  const was = phone.dataset.open;
  $('q').blur();
  open('');
  sheetView = null;
  if (was === 'deck') renderPages();
}
let toasting;
function toast(text, action, label) {
  const el = $('toast');
  el.innerHTML = `<span>${esc(text)}</span>${action ? `<button data-act="${action}">${esc(label)}</button>` : ''}`;
  el.classList.add('show');
  clearTimeout(toasting);
  toasting = setTimeout(() => el.classList.remove('show'), action ? 5000 : 2600);
}

/* ---------- Поиск ---------- */
let into = null, picked = 0, hints = [];
function ask(tab) {
  into = tab;
  open('search');
  const q = $('q');
  q.value = tab ? decodeURI(tab.url).replace(/^https:\/\//, '').replace(/\/$/, '') : '';
  q.focus({ preventScroll: true });
  q.select();
  suggest('');
}
function suggest(text) {
  picked = 0;
  const kinds = { open: ['open', 'Открыть адрес'], search: ['search', 'Искать'], tab: ['', 'Перейти на вкладку'], history: ['', ''] };
  hints = text.trim() ? call({ do: 'suggest', text }).data
    : [...new Map(orderOf(space()).map((t) => [t.url, { kind: 'tab', title: t.title, url: t.url, tab: t.id }])).values()].slice(0, 7);
  $('hints').innerHTML = hints.map((h, i) => {
    const host = h.url && new URL(h.url).hostname, [mark, note] = kinds[h.kind];
    return `<button class="hint ${i === 0 && text ? 'pick' : ''}" data-act="hint" data-i="${i}">${mark ? `<span class="mark">${icon(mark)}</span>` : tile(host, h.title)}<div><b>${esc(h.title)}</b><small>${esc(note || host)}</small></div></button>`;
  }).join('') || '<p class="empty">Введите запрос или адрес. Забытая раскладка исправится сама.</p>';
}
function choose(h) {
  const target = into;
  shut();
  if (h.kind === 'tab') act({ do: 'activate', tab: h.tab });
  else act({ do: 'go', input: h.url || h.title, tab: target?.id ?? null });
}

/* ---------- Быстрый просмотр ---------- */
function glance(url) {
  navigator.vibrate?.(10);
  open('glance');
  glanceUrl = url;
  $('glance').innerHTML = `<div class="hold"></div><nav><button class="thin" data-act="shut" aria-label="Закрыть">${icon('close')}</button><button data-act="glance-later">В фоне</button><button class="main" data-act="glance-open">${icon('open', 20)}Вкладкой</button></nav>`;
  $('glance').firstChild.append(build(url).el);
}

/* ---------- Листы ---------- */
const button = (action, name, text, extra = '') => `<button data-act="${action}" class="${extra}">${icon(name)}<span>${text}</span></button>`;
const toggle = (action, on, title, note) => `<button class="line" role="switch" aria-checked="${on}" data-act="${action}"><span>${title}<small>${note}</small></span><span class="switch"></span></button>`;
let draft = null;
const sheets = {
  more() {
    const t = view.active, entry = loaded.get(t.id), site = view.trusted.includes(t.host), n = entry.blocked.length;
    return `<h2>${esc(t.title)}</h2><p>${esc(t.host)}</p>
      ${toggle('trust', !site && view.shield, 'Защита на этом сайте', !view.shield ? 'Выключена в настройках' : site ? 'Реклама показывается' : `Заблокировано запросов: ${n}`)}
      <div class="acts">${button('reader', 'reader', entry.el.classList.contains('reading') ? 'Обычный вид' : 'Режим чтения')}${button('copy', 'copy', 'Скопировать адрес')}
      ${t.kind === 'normal' ? button('pin', 'pin', 'Закрепить') : button('unpin', 'pin', 'Открепить')}${t.kind === 'essential' || space().private ? '' : button('everywhere', 'star', 'Показать во всех')}
      ${t.forward ? button('forward', 'forward', 'Вперёд') : ''}${t.kind === 'essential' ? '' : button('move', 'move', 'Перенести')}${button('deck', 'side', 'Все вкладки')}${button('new', 'plus', 'Новая вкладка')}
      ${button('close-this', 'close', t.kind === 'normal' ? 'Закрыть вкладку' : 'Усыпить вкладку', 'wide bad')}</div>`;
  },
  reader: () => `<h2>Режим чтения</h2><div class="seg"><button data-act="zoom" data-by="-0.1">Мельче</button><button data-act="zoom" data-by="0.1">Крупнее</button></div><button class="go" data-act="reader">Обычный вид</button>`,
  move() {
    const others = view.spaces.filter((s) => s.id !== view.space && s.private === space().private);
    return `<h2>Куда перенести</h2><div class="acts">${others.map((s) => `<button data-act="move-to" data-space="${s.id}">${icon(s.icon)}<span>${esc(s.name)}</span></button>`).join('')}</div>${others.length ? '' : '<p>Других подходящих пространств нет.</p>'}`;
  },
  settings: () => `<h2>Настройки</h2>
    ${toggle('shield', view.shield, 'Блокировать рекламу', `Правил в учебном списке: ${ruleCount}`)}
    <div class="sub"><span>Поиск</span></div><div class="seg">${[['duckduckgo', 'DuckDuckGo'], ['google', 'Google'], ['yandex', 'Яндекс']].map(([id, name]) => `<button class="${view.engine === id ? 'on' : ''}" data-act="engine" data-engine="${id}">${name}</button>`).join('')}</div>
    <div class="acts">${button('history', 'history', 'История')}${button('tidy', 'leaf', 'Убрать вкладки старше 12 часов')}${button('reset', 'trash', 'Начать прототип заново', 'wide bad')}</div>`,
  history() {
    const list = call({ do: 'history', text: '' }).data;
    return `<h2>История</h2>${list.length ? '' : '<p>Пока пусто.</p>'}${list.slice(0, 40).map((v) => `<div class="row"><button data-act="visit" data-to="${esc(v.url)}">${tile(v.host, v.title)}<span>${esc(v.title)}</span></button></div>`).join('')}${list.length ? '<button class="text" data-act="history-clear">Очистить историю</button>' : ''}`;
  },
  space: () => `<h2>${draft.id ? 'Пространство' : 'Новое пространство'}</h2><input id="space-name" maxlength="24" placeholder="Название" aria-label="Название" value="${esc(draft.name)}">
    <div class="picks">${[200, 235, 285, 340, 20, 60, 110, 160].map((h) => `<button class="dot ${draft.hue === h ? 'on' : ''}" style="--c:${h}" data-act="hue" data-hue="${h}" aria-label="Цвет ${h}"></button>`).join('')}</div>
    <div class="picks">${(draft.private ? ['mask', ...spaceIcons] : spaceIcons).map((n) => `<button class="${draft.icon === n ? 'on' : ''}" data-act="glyph" data-name="${n}" aria-label="Значок ${n}">${icon(n)}</button>`).join('')}</div>
    ${draft.id ? '' : toggle('private', draft.private, 'Приватное', 'История и вкладки не сохраняются')}
    <button class="go" data-act="space-save">${draft.id ? 'Сохранить' : 'Создать'}</button>${draft.id && view.spaces.length > 1 ? `<div class="acts">${button('space-remove', 'trash', 'Удалить пространство', 'wide bad')}</div>` : ''}`,
};
let ruleCount = 0;
function sheet(name) {
  sheetView = name;
  $('sheet').innerHTML = sheets[name]();
  if (phone.dataset.open !== 'sheet') open('sheet');
}
const keepName = () => { if ($('space-name')) draft.name = $('space-name').value; };
function reloadAll() { loaded.clear(); }

/* ---------- Действия ---------- */
const actions = {
  side: () => { open('side'); aim(false); },
  shut,
  deck: () => open('deck'),
  ask: () => ask(view.active),
  new: () => ask(null),
  back: () => act({ do: 'back', tab: view.active.id }),
  forward: () => { shut(); act({ do: 'forward', tab: view.active.id }); },
  more: () => sheet('more'),
  settings: () => sheet('settings'),
  history: () => sheet('history'),
  move: () => sheet('move'),
  pick: (d) => { send({ do: 'activate', tab: +d.tab }); shut(); render(); },
  home: (d) => { send({ do: 'home', tab: +d.tab }); render(); },
  close: (d) => { act({ do: 'close', tab: +d.tab }); closed('Вкладка закрыта'); },
  'close-this': () => { const kept = view.active.kind !== 'normal'; shut(); act({ do: 'close', tab: view.active.id }); if (!kept) closed('Вкладка закрыта'); },
  'close-all': () => { const n = act({ do: 'close_all' }).data.closed; closed(`Закрыто вкладок: ${n}`); },
  reopen: () => { $('toast').classList.remove('show'); act({ do: 'reopen' }); },
  hint: (d) => choose(hints[d.i]),
  visit: (d) => { shut(); act({ do: 'open', url: d.to }); },
  pin: () => keep('pinned', 'Вкладка закреплена'),
  unpin: () => keep('normal', 'Вкладка откреплена'),
  everywhere: () => keep('essential', 'Теперь вкладка видна во всех пространствах'),
  'move-to': (d) => { const id = view.active.id; shut(); act({ do: 'move', tab: id, space: +d.space }); toast(`Перенесено в «${view.spaces.find((s) => s.id === +d.space).name}»`); },
  async copy() {
    const url = view.active.url;
    shut();
    try { await navigator.clipboard.writeText(url); toast('Адрес скопирован'); } catch { toast(url); }
  },
  reader() {
    const el = loaded.get(view.active.id).el, on = el.classList.toggle('reading');
    el.scrollTop = 0;
    el.style.setProperty('--zoom', zoom);
    if (on) sheet('reader'); else shut();
  },
  zoom(d) {
    zoom = Math.min(1.5, Math.max(0.8, zoom + +d.by));
    loaded.get(view.active.id).el.style.setProperty('--zoom', zoom);
  },
  trust() {
    if (!view.shield) return toast('Защита выключена в настройках');
    const { host } = view.active;
    send({ do: 'trust', host, on: !view.trusted.includes(host) });
    reloadAll(); render(); sheet('more');
  },
  shield() { send({ do: 'shield', on: !view.shield }); reloadAll(); render(); sheet('settings'); },
  engine(d) { send({ do: 'engine', engine: d.engine }); sheet('settings'); },
  tidy() { shut(); const n = act({ do: 'tidy', hours: 12 }).data.tidied; toast(n ? `Убрано вкладок: ${n}` : 'Старых вкладок нет'); },
  'history-clear': () => { act({ do: 'clear_history' }); sheet('history'); },
  reset() { try { clearTimeout(saving); localStorage.removeItem(KEY); } catch { /* нечего стирать */ } location.reload(); },
  space: (d) => { act({ do: 'space_go', space: +d.space }); },
  'space-new': () => { draft = { name: '', hue: 285, icon: 'moon', private: false }; sheet('space'); },
  'space-edit': (d) => { draft = { ...view.spaces.find((s) => s.id === +d.space) }; sheet('space'); },
  hue: (d) => { keepName(); draft.hue = +d.hue; sheet('space'); },
  glyph: (d) => { keepName(); draft.icon = d.name; sheet('space'); },
  private: () => { keepName(); draft.private = !draft.private; draft.icon = draft.private ? 'mask' : 'moon'; draft.name ||= draft.private ? 'Приватное' : ''; sheet('space'); },
  'space-save'() {
    keepName();
    const { id, name, icon: glyph, hue } = draft;
    const reply = send(id ? { do: 'space_edit', space: id, name, icon: glyph, hue } : { do: 'space_add', name, icon: glyph, hue, private: draft.private });
    if (reply.ok) { open('side'); render(); }
  },
  'space-remove'() {
    // Обычные вкладки попадают в закрытые, их можно вернуть.
    const reply = send({ do: 'space_remove', space: draft.id });
    if (reply.ok) { open('side'); render(); toast(`Пространство «${draft.name}» удалено`); }
  },
  'glance-open': () => { const url = glanceUrl; shut(); act({ do: 'open', url }); },
  'glance-later': () => { const url = glanceUrl; shut(); act({ do: 'open', url, background: true }); toast('Открыто в фоне'); },
};
const closed = (text) => (view.closed.length && !space().private ? toast(text, 'reopen', 'Вернуть') : toast(text));
function keep(kind, text) {
  const id = view.active.id;
  shut();
  if (act({ do: 'keep', tab: id, kind }).ok) toast(text);
}
function follow(url) {
  if (phone.dataset.open === 'glance') return glance(new URL(url).href);
  const tab = view.active;
  act(tab ? { do: 'go', input: url, tab: tab.id } : { do: 'open', url });
}

/* ---------- Касания ---------- */
let muted = false; // клик сразу после жеста не считается нажатием
document.addEventListener('click', (e) => {
  if (muted) { muted = false; e.preventDefault(); e.stopPropagation(); return; }
  const link = e.target.closest('[data-url]'), control = e.target.closest('[data-act]');
  if (link) follow(link.dataset.url);
  else if (control && !control.disabled) actions[control.dataset.act](control.dataset);
}, true);
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && phone.dataset.open) shut();
  else if (e.key === 'Enter' && e.target.matches('[data-url]')) follow(e.target.dataset.url);
});
$('q').addEventListener('input', (e) => suggest(e.target.value));
$('q').addEventListener('keydown', (e) => {
  if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
  e.preventDefault();
  picked = Math.max(0, Math.min(hints.length - 1, picked + (e.key === 'ArrowDown' ? 1 : -1)));
  [...$('hints').children].forEach((el, i) => el.classList.toggle('pick', i === picked));
});
$('ask').addEventListener('submit', (e) => {
  e.preventDefault();
  if ($('q').value.trim() && hints[picked]) choose(hints[picked]);
});

/** Общий жест: определяет ось, ведёт за пальцем, отдаёт смещение и скорость. */
function gesture(e, axes, { begin, move, end }) {
  const { clientX: x0, clientY: y0, pointerId } = e;
  let axis = null, last = [x0, y0, e.timeStamp], speed = [0, 0];
  const onMove = (m) => {
    if (m.pointerId !== pointerId) return;
    const dx = m.clientX - x0, dy = m.clientY - y0;
    if (!axis) {
      if (Math.hypot(dx, dy) < 8) return;
      axis = Math.abs(dx) > Math.abs(dy) ? 'x' : 'y';
      if (!axes(axis, dx, dy)) return stop();
      phone.classList.add('drag');
      begin?.(axis);
    }
    const dt = Math.max(1, m.timeStamp - last[2]);
    speed = [(m.clientX - last[0]) / dt, (m.clientY - last[1]) / dt];
    last = [m.clientX, m.clientY, m.timeStamp];
    move(dx, dy, axis);
  };
  const onUp = (u) => {
    if (u.pointerId !== pointerId) return;
    stop();
    if (!axis) return;
    muted = u.type === 'pointerup';
    setTimeout(() => { muted = false; }, 60);
    phone.classList.remove('drag');
    void phone.offsetWidth; // без этого возврат на место не анимируется
    const cancelled = u.type === 'pointercancel';
    end(cancelled ? 0 : last[0] - x0, cancelled ? 0 : last[1] - y0, axis, cancelled ? [0, 0] : speed);
  };
  const stop = () => {
    removeEventListener('pointermove', onMove);
    removeEventListener('pointerup', onUp);
    removeEventListener('pointercancel', onUp);
  };
  addEventListener('pointermove', onMove);
  addEventListener('pointerup', onUp);
  addEventListener('pointercancel', onUp);
}

/** Строка адреса: вбок — соседняя вкладка, вверх — все вкладки. */
function barGesture(e) {
  let width, slots, here;
  const tabs = orderOf(space()), at = tabs.findIndex((t) => t.id === view.active?.id);
  const prev = at > 0 ? tabs[at - 1] : at < 0 ? tabs.at(-1) : undefined;
  const next = at < 0 ? undefined : tabs[at + 1] ?? null; // null — стартовый экран
  const place = (dx) => slots.forEach(([slot, side]) => { slot.style.transform = `translateX(${side * width + dx}px)`; });
  gesture(e, (axis, _, dy) => axis === 'x' || dy < 0, {
    begin(axis) {
      if (axis !== 'x') return;
      width = pages.clientWidth + 12;
      here = pages.firstElementChild;
      slots = [[here, 0]];
      if (prev) slots.push([slotFor(prev), -1]);
      if (next !== undefined) slots.push([slotFor(next), 1]);
      slots.slice(1).forEach(([slot]) => pages.append(slot));
      settle(prev); settle(next);
      place(0);
    },
    move(dx, dy, axis) {
      if (axis === 'x') place((dx > 0 && !prev) || (dx < 0 && next === undefined) ? dx / 4 : dx);
      else front.style.transform = `translateY(${Math.min(0, dy) / 3}px) scale(${1 - Math.min(0.28, Math.max(0, -dy) / 900)})`;
    },
    end(dx, dy, axis, [vx, vy]) {
      if (axis === 'y') {
        front.style.transform = '';
        if (dy < -70 || vy < -0.5) open('deck');
        return;
      }
      const go = Math.abs(dx) > width * 0.3 || Math.abs(vx) > 0.45 && Math.sign(vx) === Math.sign(dx);
      const side = !go ? 0 : dx < 0 && next !== undefined ? 1 : dx > 0 && prev ? -1 : 0;
      place(-side * width);
      setTimeout(() => {
        const target = side === 1 ? next : prev;
        if (side) send(target ? { do: 'activate', tab: target.id } : { do: 'start' });
        render();
      }, 300);
    },
  });
}

/** Страница вправо — панель, карточка влево — закрыть. */
function sideGesture(e, opened) {
  const width = phone.clientWidth - 58;
  gesture(e, (axis, dx) => axis === 'x' && (opened || dx > 0), {
    begin() { phone.classList.add('peek'); if (!opened) aim(false); },
    move(dx) {
      const p = Math.min(1, Math.max(0, (opened ? 1 : 0) + dx / width));
      front.style.transform = `translateX(${p * width}px) scale(${1 - 0.06 * p})`;
      front.style.borderRadius = `${40 * p}px`;
    },
    end(dx, _, __, [vx]) {
      phone.classList.remove('peek');
      front.style.transform = front.style.borderRadius = '';
      const p = (opened ? 1 : 0) + dx / width;
      open(vx > 0.4 ? 'side' : vx < -0.4 ? '' : p > 0.4 ? 'side' : '');
    },
  });
}

/** Карточка в списке вкладок: смахнуть влево — закрыть. */
function thumbGesture(e, thumb) {
  const tab = tabById(+thumb.dataset.tab);
  if (tab.kind !== 'normal') return;
  gesture(e, (axis, dx) => axis === 'x' && dx < 0, {
    move(dx) { thumb.style.transform = `translateX(${Math.min(0, dx)}px)`; thumb.style.opacity = 1 + Math.min(0, dx) / 260; },
    end(dx, _, __, [vx]) {
      if (dx < -80 || vx < -0.5) actions.close({ tab: tab.id });
      else thumb.style.transform = thumb.style.opacity = '';
    },
  });
}

let holding;
const drop = () => clearTimeout(holding);
phone.addEventListener('pointerdown', (e) => {
  if (!e.isPrimary || e.button) return;
  muted = false;
  const at = (selector) => e.target.closest(selector);
  const thumb = at('.thumb');
  if (at('#pill')) barGesture(e);
  else if (at('#cover')) sideGesture(e, true);
  else if (at('#pages') && !at('pre')) sideGesture(e, false);
  else if (thumb) thumbGesture(e, thumb);
  const link = at('#pages [data-url]');
  if (link) {
    const [x, y] = [e.clientX, e.clientY];
    const slip = (m) => { if (Math.hypot(m.clientX - x, m.clientY - y) > 8) finish(); };
    const finish = () => { drop(); removeEventListener('pointermove', slip); removeEventListener('pointerup', finish); removeEventListener('pointercancel', finish); };
    addEventListener('pointermove', slip); addEventListener('pointerup', finish); addEventListener('pointercancel', finish);
    drop();
    holding = setTimeout(() => {
      finish();
      glance(link.dataset.url);
      // Палец ещё на экране: его отпускание не должно ничего нажать.
      addEventListener('pointerup', () => { muted = true; setTimeout(() => { muted = false; }, 60); }, { once: true });
    }, 430);
  }
});
phone.addEventListener('contextmenu', (e) => {
  const link = e.target.closest('[data-url]');
  if (link) { e.preventDefault(); if (!glanceUrl) glance(link.dataset.url); }
});
new ResizeObserver(() => { if (view) { aim(false); if (phone.dataset.open === 'deck') renderDeck(); } }).observe(phone);

/* ---------- Запуск ---------- */
function seed() {
  const add = (url, kind) => {
    const { tab } = send({ do: 'open', url }).data;
    send({ do: 'commit', tab, url, title: makePage(url).title });
    if (kind) send({ do: 'keep', tab, kind });
    return tab;
  };
  add('https://pogoda.example/', 'essential');
  add('https://seans.example/', 'essential');
  add('https://gory.example/', 'pinned');
  const first = add('https://gory.example/pervyi-marshrut');
  add('https://kuhnya.example/lukovyi-pirog');
  send({ do: 'space_go', space: 2 });
  add('https://rust-zametki.example/', 'pinned');
  add('https://rust-zametki.example/oshibki');
  send({ do: 'space_go', space: 3 });
  add('https://rust-zametki.example/obshchee-yadro');
  send({ do: 'activate', tab: first });
}
try {
  $('ask-icon').innerHTML = icon('search', 20);
  await start('shtil.wasm');
  ruleCount = send({ do: 'filters', text: filters }).data.rules;
  let saved = null;
  try { saved = JSON.parse(localStorage.getItem(KEY)); } catch { /* начнём с чистого листа */ }
  if (!saved || !send({ do: 'import', data: saved }, true).ok) seed();
  render();
} catch (error) {
  pages.innerHTML = `<div class="page"><article><h1>Не запустилось</h1><p>Ядро не загрузилось: ${esc(error.message)}. Обновите страницу.</p></article></div>`;
  throw error;
}
