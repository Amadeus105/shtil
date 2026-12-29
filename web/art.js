// Рисунки прототипа. Свет везде слева сверху.
let n = 0;
const svg = (w, h, draw) => {
  const id = `g${++n}`;
  return `<svg class="art" viewBox="0 0 ${w} ${h}" preserveAspectRatio="xMidYMax slice" aria-hidden="true">${draw(id)}</svg>`;
};
const grad = (id, a, b) => `<linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient>`;

export const art = {
  mountain: () => svg(400, 260, (g) => `<defs>${grad(g, '#7fb4d8', '#f5dcc4')}${grad(g + 'a', '#4d6f8f', '#7d9ab0')}</defs>
    <path fill="url(#${g})" d="M0 0h400v260H0z"/><circle cx="96" cy="70" r="24" fill="#fff4dc"/>
    <path fill="#b7c9d6" d="M0 176l62-52 40 30 58-62 66 70 46-34 60 46 68-40v126H0z"/>
    <path fill="url(#${g}a)" d="M60 260l128-190 34 46 22-20 116 164z"/>
    <path fill="#33506c" d="M188 70l34 46 22-20 116 164H214l-22-76 10-40z"/>
    <path fill="#fff" d="M188 70l-46 68 20-8 14 14 14-20 12 0z"/><path fill="#cfdeea" d="M188 70l34 46-14 18-18-10-2-20z"/>
    <path fill="#294536" d="M0 260v-34l16-26 14 24 16-36 18 38 14-22 20 30 18-14 22 26 30-8 40 12 60-10 40 6 26-22 14 18 18-34 16 32 18-22v42z"/>`),
  sea: () => svg(400, 260, (g) => `<defs>${grad(g, '#5b8fb8', '#f3d9b8')}${grad(g + 'a', '#3e86a0', '#16485f')}</defs>
    <path fill="url(#${g})" d="M0 0h400v150H0z"/><circle cx="280" cy="126" r="30" fill="#fff0cf"/><path fill="url(#${g}a)" d="M0 146h400v114H0z"/>
    <path fill="#ffe9c4" opacity=".7" d="M250 152h60l-6 6h-48zM258 168h46l-8 5h-34zM246 186h70l-14 6h-44zM262 208h40l-8 5h-26z"/>
    <path fill="#0f3547" d="M0 260v-52c40-14 70 4 100 14s60 6 90 38z"/>`),
  pie: () => svg(400, 260, (g) => `<defs>${grad(g, '#e9b872', '#c77f3a')}</defs><path fill="#33564f" d="M0 0h400v260H0z"/><path fill="#294842" d="M0 178h400v82H0z"/>
    <ellipse cx="206" cy="176" rx="150" ry="52" fill="#1d3631"/><ellipse cx="200" cy="162" rx="150" ry="54" fill="#f2ece0"/><ellipse cx="200" cy="157" rx="126" ry="43" fill="#d9cfbe"/>
    <path fill="#a4602a" d="M88 138c0 34 50 52 112 52s112-18 112-52v-8H88z"/><ellipse cx="200" cy="130" rx="112" ry="42" fill="url(#${g})"/>
    <ellipse cx="200" cy="128" rx="92" ry="32" fill="#f3d48f"/>
    ${[[150, 122], [186, 112], [228, 116], [256, 130], [216, 140], [170, 142]].map(([x, y]) => `<g fill="none" stroke="#b9743a" stroke-width="3"><ellipse cx="${x}" cy="${y}" rx="17" ry="7"/><ellipse cx="${x}" cy="${y}" rx="9" ry="3.500"/></g>`).join('')}
    <path fill="none" stroke="#fff" stroke-width="5" stroke-linecap="round" opacity=".35" d="M160 70c-10-14 10-20 0-36M204 62c-10-14 10-20 0-36M248 70c-10-14 10-20 0-36"/>`),
  film: () => svg(400, 260, (g) => `<defs>${grad(g, '#20284f', '#c4687a')}</defs><path fill="url(#${g})" d="M0 0h400v260H0z"/><circle cx="292" cy="82" r="36" fill="#ffe3c0"/>
    <path fill="#151a38" d="M0 260v-84h40v-34h44v48h30v-74h52v60h34v-30h60v46h26v-68h48v52h66v84z"/>
    <path fill="#ffcf7a" d="M50 156h8v8h-8zM66 172h8v8h-8zM124 132h8v8h-8zM144 150h8v8h-8zM212 176h8v8h-8zM238 190h8v8h-8zM296 140h8v8h-8zM316 162h8v8h-8zM356 188h8v8h-8z"/>
    <path fill="#0b0e20" d="M150 260c0-30 12-44 30-44s30 14 30 44z"/><circle cx="180" cy="204" r="14" fill="#0b0e20"/>`),
  gears: () => svg(400, 260, (g) => `<defs>${grad(g, '#c9552c', '#8f3418')}</defs><path fill="#f0e6da" d="M0 0h400v260H0z"/>
    ${[[150, 140, 74, 14], [274, 104, 46, 10]].map(([x, y, r, t], k) => `<g transform="translate(${x} ${y})"><g fill="${k ? '#3b4a57' : `url(#${g})`}">${Array.from({ length: t }, (_, i) => `<rect x="-9" y="${-r - 13}" width="18" height="24" rx="4" transform="rotate(${(360 / t) * i + (k ? 8 : 0)})"/>`).join('')}<circle r="${r}"/></g><circle r="${r * 0.62}" fill="#f0e6da"/><circle r="${r * 0.24}" fill="${k ? '#3b4a57' : '#8f3418'}"/>${[0, 60, 120].map((a) => `<rect x="${-r * 0.68}" y="-5" width="${r * 1.36}" height="10" fill="${k ? '#3b4a57' : '#8f3418'}" transform="rotate(${a})"/>`).join('')}</g>`).join('')}`),
  sky: () => svg(400, 260, (g) => `<defs>${grad(g, '#3f86c9', '#bfe0f2')}</defs><path fill="url(#${g})" d="M0 0h400v260H0z"/><circle cx="292" cy="84" r="42" fill="#ffd970"/>
    <path fill="#dcebf5" d="M96 200a34 34 0 0 1 6-67 50 50 0 0 1 94-10 40 40 0 0 1 58 34 24 24 0 0 1-4 43z"/><path fill="#fff" d="M84 190a34 34 0 0 1 6-67 50 50 0 0 1 94-10 40 40 0 0 1 58 34 24 24 0 0 1-4 43z"/>`),
};

// Море на стартовом экране. Цвет берётся из пространства через --h.
export const horizon = () => `<svg class="horizon" viewBox="0 0 400 520" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
  <defs><linearGradient id="hs" x1="0" y1="0" x2="0" y2="1"><stop class="s1"/><stop offset="1" class="s2"/></linearGradient>
  <linearGradient id="hw" x1="0" y1="0" x2="0" y2="1"><stop class="w1"/><stop offset="1" class="w2"/></linearGradient></defs>
  <path fill="url(#hs)" d="M0 0h400v322H0z"/><circle class="sun" cx="262" cy="270" r="46"/>
  <path class="far" d="M0 320v-22c30-10 52-26 84-22s44 20 78 26 40 8 62 18zM322 320c20-14 44-20 78-24v24z"/>
  <path fill="url(#hw)" d="M0 318h400v202H0z"/>
  <path class="glint" d="M222 326h82l-8 5h-64zM234 342h60l-10 5h-42zM214 360h96l-16 6h-66zM236 382h54l-12 6h-32zM220 406h84l-18 7h-50zM244 434h40l-10 6h-22z"/>
  <g class="boat"><path d="M104 366h54c-4 12-12 16-22 16h-14c-10 0-16-6-18-16z"/><path class="sail" d="M129 312v48h-22c8-12 16-28 22-48z"/><path class="sail2" d="M134 320c8 12 14 26 17 40h-17z"/><path class="shade" d="M108 388h48l-10 5h-28zM116 399h30l-6 4h-18z"/></g>
</svg>`;
