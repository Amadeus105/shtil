// Ненастоящие сайты прототипа. Домен .example зарезервирован и никому не принадлежит.
import { art } from './art.js';

export const esc = (s) => String(s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
// В текстах: [слова](адрес) — ссылка, `код` — моноширинный.
const rich = (s) => esc(s)
  .replace(/\[([^\]]+)\]\(([^)]+)\)/g, '<a role="link" tabindex="0" data-url="$2">$1</a>')
  .replace(/`([^`]+)`/g, '<code>$1</code>');

const G = 'https://gory.example', K = 'https://kuhnya.example', P = 'https://pogoda.example', R = 'https://rust-zametki.example', F = 'https://seans.example';

const sites = {
  'gory.example': {
    name: 'Горный листок', color: '#2f5673', art: 'mountain',
    pages: {
      '/': { title: 'Горный листок', lead: 'Короткие истории о горах и о том, как туда собраться.', list: ['/pervyi-marshrut', '/ryukzak', '/ozero'] },
      '/pervyi-marshrut': { title: 'Первый зимний маршрут: выбирайте скучный', lead: 'Лучший маршрут для начала тот, с которого легко повернуть назад.', body: [
        'Зимой знакомая тропа становится другой: идёте вдвое медленнее, а темнеет рано. Поэтому берите путь, который уже проходили летом, и делите его пополам.',
        'За день до выхода откройте [прогноз на выходные](' + P + '/). Ветер важнее температуры: при сильном ветре минус пять ощущаются как минус пятнадцать.',
        '## Время разворота', 'Назначьте его дома и запишите. Если к этому часу вы не дошли до цели, разворачиваетесь без обсуждений. Гора никуда не денется.',
        'Что положить с собой, мы разобрали в заметке [про рюкзак на один день](' + G + '/ryukzak). А если хочется просто погулять, сходите [к замёрзшему озеру](' + G + '/ozero).',
        '## Скажите кому-нибудь', 'Отправьте близкому человеку маршрут и время возвращения. Это занимает минуту и помогает больше любого снаряжения.'] },
      '/ryukzak': { title: 'Рюкзак на один день', lead: 'Восемь вещей, которые действительно пригодятся.', body: [
        'Термос, запасные перчатки, налобный фонарь, куртка на привал, аптечка, еда на один лишний раз, заряженный телефон в тепле и бумажная карта.',
        'Фонарь нужен всегда, даже если вы собираетесь вернуться к обеду. Куртку надевают на остановке, а не тогда, когда уже холодно.',
        'В термос хорошо идёт бульон, а к нему [луковый пирог](' + K + '/lukovyi-pirog): он не мёрзнет и не крошится. Дальше остаётся [выбрать маршрут](' + G + '/pervyi-marshrut).'] },
      '/ozero': { title: 'К замёрзшему озеру и обратно', lead: 'Прогулка на три часа без набора высоты.', art: 'sea', body: [
        'Тропа начинается у последней остановки и сразу уходит в лес. Через час деревья расступаются, и видно озеро.', 'На лёд лучше не выходить: у берега бьют ключи, и он там тонкий даже в январе. Самый красивый вид всё равно с левого склона.',
        'Перед выходом проверьте [погоду](' + P + '/).'] },
    },
  },
  'kuhnya.example': {
    name: 'Тихая кухня', color: '#33564f', art: 'pie',
    pages: {
      '/': { title: 'Тихая кухня', lead: 'Рецепты на вечер, когда никуда не надо.', list: ['/lukovyi-pirog', '/bulon'] },
      '/lukovyi-pirog': { title: 'Луковый пирог на вечер', lead: 'Час времени, шесть порций, одна сковорода и одна форма.', body: [
        '## Что понадобится', '- 1 кг лука\n- 250 г муки и 125 г холодного масла\n- 3 яйца\n- 200 мл сливок\n- 100 г твёрдого сыра\n- соль, перец, щепотка мускатного ореха',
        '## Как готовить', 'Порубите масло с мукой и щепоткой соли, добавьте одно яйцо и соберите тесто. Уберите его в холодильник на полчаса.',
        'Лук нарежьте тонко и томите на слабом огне 35 минут, пока он не станет золотым. Торопиться нельзя: на сильном огне он сгорит, а сладким не станет.',
        'Выложите тесто в форму, сверху лук, залейте яйцами со сливками и сыром. Пеките 35 минут при 180 °C.', 'Хорошо подходит к [домашнему бульону](' + K + '/bulon). Холодным его удобно взять [в поход](' + G + '/ryukzak).'] },
      '/bulon': { title: 'Бульон, который варится сам', lead: 'Десять минут работы и три часа тишины.', body: [
        'Положите в кастрюлю курицу, луковицу, морковь и залейте холодной водой. Доведите почти до кипения и уменьшите огонь до минимума.', 'Главное, чтобы вода едва дрожала. Тогда бульон останется прозрачным, и его не придётся осветлять.', 'Посолите в самом конце. К нему подойдёт [луковый пирог](' + K + '/lukovyi-pirog).'] },
    },
  },
  'pogoda.example': {
    name: 'Погода', color: '#2f74b5', art: 'sky',
    pages: { '/': { title: 'Погода на выходные', lead: 'Суббота ясная, к вечеру воскресенья придёт снег.', days: [['Суббота, утро', '−9°', 'ясно, ветер 2 м/с'], ['Суббота, день', '−4°', 'ясно, ветер 3 м/с'], ['Суббота, вечер', '−8°', 'малооблачно, 3 м/с'], ['Воскресенье, утро', '−7°', 'облачно, 6 м/с'], ['Воскресенье, день', '−3°', 'облачно, 9 м/с'], ['Воскресенье, вечер', '−5°', 'снег, 11 м/с']], body: ['Для [первого маршрута](' + G + '/pervyi-marshrut) лучше суббота. Прогноз выдуман, как и весь этот сайт.'] } },
  },
  'rust-zametki.example': {
    name: 'Заметки о Rust', color: '#a5421f', art: 'gears',
    pages: {
      '/': { title: 'Заметки о Rust', lead: 'Практика без лишней теории.', list: ['/obshchee-yadro', '/oshibki'] },
      '/obshchee-yadro': { title: 'Одно ядро на все экраны', lead: 'Как вынести логику приложения в Rust и не пожалеть.', body: [
        'Интерфейс у каждой платформы свой, а правила одни. Их и выносим: вкладки, историю, разбор адресов. Экран получает готовый снимок и просто рисует его.',
        '```pub extern "C" fn call(\n    browser: *mut Browser,\n    request: *const u8,\n    len: usize,\n) -> *mut u8```',
        'Граница из одной функции скучная, и это её достоинство: любую ошибку можно повторить, отправив тот же запрос ещё раз.',
        'Что делать, когда запрос не удался, читайте в заметке [про ошибки](' + R + '/oshibki).'] },
      '/oshibki': { title: 'Ошибки как часть ответа', lead: '`Result` хорош тем, что про него нельзя забыть.', body: [
        'Паника в ядре уронит всё приложение, поэтому наружу она выходить не должна. Любая команда возвращает либо данные, либо понятный текст.', '```fn close(&mut self, id: u32)\n    -> Result<(), &\'static str>```', 'Проверять это удобно [на общем ядре](' + R + '/obshchee-yadro): тесты не зависят от экрана.'] },
    },
  },
  'seans.example': {
    name: 'Вечерний сеанс', color: '#3a2f5e', art: 'film',
    pages: { '/': { title: 'Что посмотреть сегодня', lead: 'Три выдуманных фильма на спокойный вечер.', body: ['## Последний трамвай', 'Вагоновожатая и единственный пассажир каждую ночь едут до конечной и каждый раз рассказывают друг другу одну историю по-разному. 98 минут.', '## Соль', 'Смотритель маяка получает письма, адресованные человеку, который жил здесь сто лет назад. 112 минут.', '## Каталог облаков', 'Документальный фильм о людях, которые двадцать лет фотографируют небо из одного окна. 74 минуты.', 'К фильму хорошо подойдёт [луковый пирог](' + K + '/lukovyi-pirog).'] } },
  },
};

export const siteOf = (host) => sites[host];
export const siteColor = (host) => sites[host]?.color || `hsl(${[...host].reduce((a, c) => (a * 31 + c.codePointAt(0)) % 360, 7)} 38% 42%)`;
export const letter = (title, host) => (sites[host]?.name || host || title || '?')[0].toUpperCase();
export const samples = [G + '/pervyi-marshrut', K + '/lukovyi-pirog', R + '/obshchee-yadro', G + '/ryukzak'];

const block = (text) => {
  if (text.startsWith('## ')) return `<h2>${rich(text.slice(3))}</h2>`;
  if (text.startsWith('```')) return `<pre>${esc(text.slice(3, -3))}</pre>`;
  if (text.startsWith('- ')) return `<ul>${text.split('\n').map((l) => `<li>${rich(l.slice(2))}</li>`).join('')}</ul>`;
  return `<p>${rich(text)}</p>`;
};
const ad = (i) => i % 2
  ? `<div class="ad" data-req="https://bannery.example/300x90/${i}.png" data-kind="image"><b>Коврики со скидкой 70%</b><span>Только сегодня, как и вчера</span></div>`
  : `<div class="ad loud" data-req="https://cdn.reklama.example/show.js?slot=${i}" data-kind="script"><b>Вы стотысячный посетитель</b><span>Заберите приз, пока он не остыл</span></div>`;

const card = (host, path) => {
  const page = sites[host].pages[path];
  return `<a class="story" role="link" tabindex="0" data-url="https://${host}${path}">${art[page.art || sites[host].art]()}<b>${esc(page.title)}</b><span>${rich(page.lead)}</span></a>`;
};

const queryOf = (url) => {
  const u = new URL(url), host = u.hostname.replace(/^www\./, '');
  return ({ 'duckduckgo.com': 'q', 'google.com': 'q', 'yandex.ru': 'text' })[host] && u.searchParams.get(({ 'duckduckgo.com': 'q', 'google.com': 'q', 'yandex.ru': 'text' })[host]);
};

/** Страница по адресу: заголовок, разметка и сетевые запросы, которые она сделала бы. */
export function page(url) {
  const u = new URL(url), host = u.hostname.replace(/^www\./, ''), site = sites[host], query = queryOf(url);
  if (query) {
    const words = query.toLowerCase().split(/\s+/);
    const all = Object.entries(sites).flatMap(([h, s]) => Object.entries(s.pages).map(([p, v]) => ({ h, p, v, s })));
    const found = all.filter(({ v, s }) => words.some((w) => `${s.name} ${v.title} ${v.lead} ${(v.body || []).join(' ')}`.toLowerCase().includes(w.length > 5 ? w.slice(0, -2) : w)));
    return { title: `${query} — поиск`, requests: [], html: `<article class="find"><h1>${esc(query)}</h1>${found.map(({ h, p, v, s }) => `<a class="hit" role="link" tabindex="0" data-url="https://${h}${p}"><small>${esc(s.name)}</small><b>${esc(v.title)}</b><span>${rich(v.lead)}</span></a>`).join('') || '<p>На сайтах прототипа ничего похожего нет. Попробуйте «горы», «пирог» или «Rust».</p>'}<p class="fine">В приложении здесь будет настоящая выдача ${esc(host)}.</p></article>` };
  }
  const data = site?.pages[u.pathname];
  if (!data) {
    const known = site ? 'Такой страницы на этом сайте нет.' : 'В прототипе сайты ненастоящие. В приложении эту страницу откроет WebKit, движок Safari.';
    return { title: site ? `${site.name}: не найдено` : host, requests: [], html: `<article class="none"><div class="tile" style="--c:${siteColor(host)}">${esc(letter('', host))}</div><h1>${esc(host)}</h1><p>${known}</p>${site ? `<p><a role="link" tabindex="0" data-url="https://${host}/">На главную</a></p>` : ''}</article>` };
  }
  const body = (data.body || []).map(block);
  if (body.length > 2) body.splice(2, 0, ad(1));
  const more = (data.list || []).map((p) => card(host, p));
  if (more.length > 1) more.splice(1, 0, ad(1));
  const days = (data.days || []).map(([a, b, c]) => `<li><span>${esc(a)}</span><b>${esc(b)}</b><small>${esc(c)}</small></li>`).join('');
  return {
    title: data.title,
    requests: [
      { url: 'https://schetchik.example/watch.js', kind: 'script' },
      { url: `https://${host}/pixel.gif?${u.pathname.length}`, kind: 'image' },
      { url: 'https://cdn.reklama.example/sync.js', kind: 'script' },
      { url: `https://${host}/style.css`, kind: 'stylesheet' },
    ],
    html: `<header style="--c:${site.color}"><a role="link" tabindex="0" data-url="https://${host}/">${esc(site.name)}</a></header>
      ${ad(2)}<figure>${art[data.art || site.art]()}</figure>
      <article><h1>${esc(data.title)}</h1><p class="lead">${rich(data.lead)}</p>${days ? `<ul class="days">${days}</ul>` : ''}${body.join('')}${more.join('')}
      <div class="sponsored"><b>Партнёрский материал</b><span>Семь подушек, которые изменят всё</span></div></article>`,
  };
}
