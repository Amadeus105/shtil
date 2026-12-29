/// Достаёт из страницы текст статьи. Наружу выходит только текст, без разметки сайта.
enum Reader {
    static let script = """
    const visible = (e) => e.offsetParent !== null || getComputedStyle(e).position === 'fixed';
    const clean = (e) => (e.innerText || '').replace(/\\s+/g, ' ').trim();
    const scores = new Map();
    for (const p of document.querySelectorAll('p, pre')) {
        const length = clean(p).length;
        if (length < 40 || !visible(p) || p.closest('nav, footer, aside, form')) continue;
        // Абзац голосует за ближайших предков: дальний получает меньше.
        let box = p.parentElement, weight = 1;
        for (let i = 0; box && box !== document.documentElement && i < 3; i++) {
            scores.set(box, (scores.get(box) || 0) + length * weight);
            weight *= 0.6;
            box = box.parentElement;
        }
    }
    const best = [...scores].sort((a, b) => b[1] - a[1])[0]?.[0];
    if (!best) return JSON.stringify({ title: '', blocks: [] });
    const title = clean(document.querySelector('h1') || {}) || document.title;
    const kinds = { H1: 'heading', H2: 'heading', H3: 'heading', H4: 'heading', LI: 'item', PRE: 'code', P: 'text', BLOCKQUOTE: 'text' };
    const blocks = [];
    for (const e of best.querySelectorAll('h1, h2, h3, h4, p, li, pre, blockquote')) {
        if (!visible(e) || e.closest('nav, footer, aside, form, button')) continue;
        if (e.parentElement.closest('li, blockquote, pre')) continue;
        const kind = kinds[e.tagName], text = kind === 'code' ? e.innerText.trim() : clean(e);
        if (text && text !== title) blocks.push({ kind, text });
        if (blocks.length >= 2000) break;
    }
    return JSON.stringify({ title, blocks });
    """
}
