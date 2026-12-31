//! Блокировка рекламы по спискам в формате EasyList.
//!
//! Одни и те же правила работают двумя путями: `check` отвечает сразу (для прототипа
//! и счётчика), `webkit_rules` готовит JSON для `WKContentRuleList`, и на iPhone
//! запросы отсекает сам WebKit.

use crate::address::{host, site};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::fmt::Write;

const IMAGE: u16 = 1;
const STYLE: u16 = 1 << 1;
const SCRIPT: u16 = 1 << 2;
const FONT: u16 = 1 << 3;
const FETCH: u16 = 1 << 4;
const MEDIA: u16 = 1 << 5;
const FRAME: u16 = 1 << 6;
const ALL: u16 = (1 << 7) - 1;

fn kind_bit(name: &str) -> Option<u16> {
    Some(match name {
        "image" => IMAGE,
        "stylesheet" => STYLE,
        "script" => SCRIPT,
        "font" => FONT,
        "xmlhttprequest" | "xhr" | "websocket" | "ping" | "other" => FETCH,
        "media" => MEDIA,
        "subdocument" | "frame" => FRAME,
        _ => return None,
    })
}

#[derive(Debug, Clone, PartialEq)]
struct Rule {
    /// Шаблон в нижнем регистре, без якорей.
    pattern: String,
    domain_anchor: bool,
    start_anchor: bool,
    end_anchor: bool,
    kinds: u16,
    third_party: Option<bool>,
    on: Vec<String>,
    not_on: Vec<String>,
}

#[derive(Debug, Clone, PartialEq)]
struct Hide {
    selector: String,
    on: Vec<String>,
    not_on: Vec<String>,
}

#[derive(Debug, Default)]
pub struct Blocker {
    block: Vec<Rule>,
    allow: Vec<Rule>,
    hide: Vec<Hide>,
    /// Быстрый поиск правил вида `||host^` по домену.
    by_host: HashMap<String, Vec<usize>>,
    generic: Vec<usize>,
    skipped: usize,
}

/// Совпадает ли домен страницы с доменом из правила или его поддоменом.
fn covers(domain: &str, page: &str) -> bool {
    page == domain || page.strip_suffix(domain).is_some_and(|p| p.ends_with('.'))
}

fn applies(on: &[String], not_on: &[String], page: &str) -> bool {
    (on.is_empty() || on.iter().any(|d| covers(d, page))) && !not_on.iter().any(|d| covers(d, page))
}

fn split_domains(list: &str, separator: char) -> (Vec<String>, Vec<String>) {
    let (mut on, mut not_on) = (vec![], vec![]);
    for domain in list
        .split(separator)
        .map(str::trim)
        .filter(|d| !d.is_empty())
    {
        match domain.strip_prefix('~') {
            Some(d) => not_on.push(d.to_lowercase()),
            None => on.push(domain.to_lowercase()),
        }
    }
    (on, not_on)
}

fn is_separator(byte: u8) -> bool {
    !(byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b'.' | b'%') || byte >= 0x80)
}

/// Совпадение с начала строки: `*` — что угодно, `^` — разделитель или конец адреса.
/// Перебор с одной точкой возврата, поэтому время не взрывается на шаблонах из звёздочек.
fn matches_at(pattern: &[u8], text: &[u8], to_end: bool) -> bool {
    let (mut p, mut t) = (0, 0);
    let mut star: Option<(usize, usize)> = None;
    loop {
        if p == pattern.len() {
            if !to_end || t == text.len() {
                return true;
            }
        } else if pattern[p] == b'*' {
            star = Some((p, t));
            p += 1;
            continue;
        } else if t < text.len()
            && (pattern[p] == text[t] || (pattern[p] == b'^' && is_separator(text[t])))
        {
            p += 1;
            t += 1;
            continue;
        } else if t == text.len() && pattern[p..].iter().all(|b| matches!(b, b'^' | b'*')) {
            return true;
        }
        match star {
            Some((sp, st)) if st < text.len() => {
                star = Some((sp, st + 1));
                p = sp + 1;
                t = st + 1;
            }
            _ => return false,
        }
    }
}

impl Rule {
    fn parse(line: &str) -> Option<Rule> {
        // Регулярные выражения не поддерживаем: WebKit понимает лишь их малую часть.
        if line.starts_with('/') && line.ends_with('/') && line.len() > 1 {
            return None;
        }
        let (body, options) = match line.rsplit_once('$') {
            Some((body, options)) if !options.contains('/') => (body, options),
            _ => (line, ""),
        };
        let mut rule = Rule {
            pattern: String::new(),
            domain_anchor: false,
            start_anchor: false,
            end_anchor: false,
            kinds: ALL,
            third_party: None,
            on: vec![],
            not_on: vec![],
        };
        let (mut only, mut except) = (0, 0);
        for option in options.split(',').map(str::trim).filter(|o| !o.is_empty()) {
            if let Some(list) = option.strip_prefix("domain=") {
                (rule.on, rule.not_on) = split_domains(list, '|');
            } else if let Some(bit) = kind_bit(option) {
                only |= bit;
            } else if let Some(bit) = option.strip_prefix('~').and_then(kind_bit) {
                except |= bit;
            } else {
                match option {
                    "third-party" | "3p" | "~first-party" => rule.third_party = Some(true),
                    "~third-party" | "1p" | "first-party" => rule.third_party = Some(false),
                    // Незнакомое условие меняет смысл правила, поэтому пропускаем его целиком.
                    _ => return None,
                }
            }
        }
        if only != 0 {
            rule.kinds = only;
        }
        rule.kinds &= !except;
        let mut body = body;
        if let Some(rest) = body.strip_prefix("||") {
            rule.domain_anchor = true;
            body = rest;
        } else if let Some(rest) = body.strip_prefix('|') {
            rule.start_anchor = true;
            body = rest;
        }
        if let Some(rest) = body.strip_suffix('|') {
            rule.end_anchor = true;
            body = rest;
        }
        rule.pattern = body.to_lowercase();
        let empty = rule.pattern.bytes().all(|b| matches!(b, b'*' | b'^'));
        // Пустой шаблон без домена заблокировал бы весь интернет.
        (rule.kinds != 0 && !(empty && rule.on.is_empty())).then_some(rule)
    }

    /// Домен для быстрого индекса, если шаблон начинается с целого домена.
    fn index_host(&self) -> Option<&str> {
        if !self.domain_anchor {
            return None;
        }
        let end = self.pattern.find(['^', '/'])?;
        let host = &self.pattern[..end];
        (!host.is_empty() && !host.contains(['*', ':'])).then_some(host)
    }

    fn matches(&self, url: &str, page: &str, kind: u16, third_party: bool) -> bool {
        if self.kinds & kind == 0
            || self.third_party.is_some_and(|t| t != third_party)
            || !applies(&self.on, &self.not_on, page)
        {
            return false;
        }
        let (pattern, text) = (self.pattern.as_bytes(), url.as_bytes());
        if self.start_anchor {
            return matches_at(pattern, text, self.end_anchor);
        }
        if self.domain_anchor {
            let start = url.find("://").map_or(0, |i| i + 3);
            let end = url[start..]
                .find(['/', '?', '#'])
                .map_or(url.len(), |i| start + i);
            return (start..end)
                .filter(|&i| i == start || text[i - 1] == b'.')
                .any(|i| matches_at(pattern, &text[i..], self.end_anchor));
        }
        (0..=text.len()).any(|i| matches_at(pattern, &text[i..], self.end_anchor))
    }

    fn webkit_filter(&self) -> String {
        let mut out = String::new();
        if self.domain_anchor {
            out.push_str("^[^:]+:(//)?([^/]+\\.)?");
        } else if self.start_anchor {
            out.push('^');
        }
        let trimmed = self.pattern.trim_end_matches('*');
        for c in trimmed.chars() {
            match c {
                '*' => out.push_str(".*"),
                '^' => out.push_str("[^a-z0-9_.%-]"),
                '.' | '+' | '?' | '$' | '{' | '}' | '(' | ')' | '[' | ']' | '|' | '\\' => {
                    out.push('\\');
                    out.push(c);
                }
                _ => out.push(c),
            }
        }
        if self.end_anchor {
            out.push('$');
        }
        if out.is_empty() { ".*".into() } else { out }
    }

    fn webkit(&self, action: &str) -> Vec<Value> {
        if !self.pattern.bytes().all(|b| b.is_ascii_graphic())
            || !plain(&self.on)
            || !plain(&self.not_on)
        {
            return vec![];
        }
        let base = |types: Value| {
            let mut trigger = json!({ "url-filter": self.webkit_filter(), "resource-type": types });
            if let Some(third) = self.third_party {
                trigger["load-type"] = json!([if third { "third-party" } else { "first-party" }]);
            }
            domains(&mut trigger, &self.on, &self.not_on);
            trigger
        };
        let types: Vec<&str> = [
            (IMAGE, "image"),
            (STYLE, "style-sheet"),
            (SCRIPT, "script"),
            (FONT, "font"),
            (FETCH, "raw"),
            (MEDIA, "media"),
        ]
        .iter()
        .filter(|(bit, _)| self.kinds & bit != 0)
        .map(|(_, name)| *name)
        .collect();
        let mut out = vec![];
        if !types.is_empty() {
            out.push(json!({ "trigger": base(json!(types)), "action": { "type": action } }));
        }
        if self.kinds & FRAME != 0 {
            // Только вложенные фреймы: саму страницу список блокировать не должен.
            let mut trigger = base(json!(["document"]));
            trigger["load-context"] = json!(["child-frame"]);
            out.push(json!({ "trigger": trigger, "action": { "type": action } }));
        }
        out
    }
}

/// Домены, которые WebKit поймёт буквально: без кириллицы и без `google.*`.
fn plain(list: &[String]) -> bool {
    list.iter().all(|d| {
        d.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
    })
}

/// Готовит списки для WebKit отдельно от состояния браузера, поэтому годится для фонового потока.
///
/// Первая строка ответа — сводка, каждая следующая — JSON одного `WKContentRuleList`.
/// Правила пишутся сразу в текст: дерево `Value` на сотню тысяч правил заняло бы почти гигабайт,
/// и iPhone закрыл бы приложение.
pub fn compile(lists: &str, limit: usize) -> String {
    let blocker = Blocker::read(lists);
    let mut out = json!({ "rules": blocker.len(), "skipped": blocker.skipped() }).to_string();
    let tail = blocker.exceptions(&[]);
    let room = limit.saturating_sub(tail.len()).max(1);
    let mut rules = blocker.rules().peekable();
    while rules.peek().is_some() {
        out.push('\n');
        let mut before = '[';
        for rule in rules.by_ref().take(room) {
            out.push(before);
            write!(out, "{rule}").expect("запись в память");
            before = ',';
        }
        for rule in &tail {
            write!(out, ",{rule}").expect("запись в память");
        }
        out.push(']');
    }
    out
}

/// WebKit не принимает `if-domain` и `unless-domain` вместе, приоритет у первого.
fn domains(trigger: &mut Value, on: &[String], not_on: &[String]) {
    let star = |list: &[String]| list.iter().map(|d| format!("*{d}")).collect::<Vec<_>>();
    if !on.is_empty() {
        trigger["if-domain"] = json!(star(on));
    } else if !not_on.is_empty() {
        trigger["unless-domain"] = json!(star(not_on));
    }
}

impl Blocker {
    pub fn parse(text: &str) -> Blocker {
        let mut out = Self::read(text);
        for (i, rule) in out.block.iter().enumerate() {
            match rule.index_host() {
                Some(host) => out.by_host.entry(host.to_string()).or_default().push(i),
                None => out.generic.push(i),
            }
        }
        out
    }

    /// Только правила. Указатель по доменам нужен лишь для `check`.
    fn read(text: &str) -> Blocker {
        let mut out = Blocker::default();
        let mut unhide: Vec<Hide> = vec![];
        for line in text.lines().map(str::trim) {
            if line.is_empty() || line.starts_with('!') || line.starts_with('[') {
                continue;
            }
            if let Some((list, selector)) = line.split_once("#@#") {
                let (on, not_on) = split_domains(list, ',');
                unhide.push(Hide {
                    selector: selector.trim().into(),
                    on,
                    not_on,
                });
            } else if let Some((list, selector)) = line.split_once("##") {
                if selector.starts_with(['+', '^']) || selector.contains(":has-text(") {
                    out.skipped += 1;
                    continue;
                }
                let (on, not_on) = split_domains(list, ',');
                out.hide.push(Hide {
                    selector: selector.trim().into(),
                    on,
                    not_on,
                });
            } else if line.contains("#?#") || line.contains("#$#") || line.contains("#%#") {
                out.skipped += 1;
            } else if let Some(rest) = line.strip_prefix("@@") {
                match Rule::parse(rest) {
                    Some(rule) => out.allow.push(rule),
                    None => out.skipped += 1,
                }
            } else {
                match Rule::parse(line) {
                    Some(rule) => out.block.push(rule),
                    None => out.skipped += 1,
                }
            }
        }
        for exception in unhide {
            if exception.on.is_empty() {
                out.hide.retain(|h| h.selector != exception.selector);
            } else {
                for hide in out
                    .hide
                    .iter_mut()
                    .filter(|h| h.selector == exception.selector)
                {
                    hide.not_on.extend(exception.on.iter().cloned());
                }
            }
        }
        out
    }

    pub fn len(&self) -> usize {
        self.block.len() + self.allow.len() + self.hide.len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    pub fn skipped(&self) -> usize {
        self.skipped
    }

    /// Нужно ли заблокировать запрос `url`, сделанный страницей `page`.
    pub fn check(&self, url: &str, page: &str, kind: &str) -> bool {
        let Some(kind) = kind_bit(kind) else {
            return false;
        };
        let url = url.to_lowercase();
        let (target, page) = (host(&url), host(page));
        let third_party = site(&target) != site(&page);
        let hit = |i: &usize| self.block[*i].matches(&url, &page, kind, third_party);
        // host() срезает www., поэтому правило ||www.site^ ищем отдельно.
        let full = format!("www.{target}");
        let mut suffix = Some(full.as_str());
        let mut blocked = false;
        while let Some(host) = suffix {
            if self
                .by_host
                .get(host)
                .is_some_and(|list| list.iter().any(hit))
            {
                blocked = true;
                break;
            }
            suffix = host.split_once('.').map(|(_, rest)| rest);
        }
        (blocked || self.generic.iter().any(hit))
            && !self
                .allow
                .iter()
                .any(|r| r.matches(&url, &page, kind, third_party))
    }

    /// Селекторы, которые надо спрятать на этой странице.
    pub fn hidden(&self, page: &str) -> Vec<&str> {
        let page = host(page);
        self.hide
            .iter()
            .filter(|h| applies(&h.on, &h.not_on, &page))
            .map(|h| h.selector.as_str())
            .collect()
    }

    /// JSON-списки для `WKContentRuleListStore`, не больше `limit` правил в каждом.
    /// Исключения действуют только внутри своего списка, поэтому повторяются в каждом.
    pub fn webkit_rules(&self, trusted: &[String], limit: usize) -> Vec<Value> {
        let tail = self.exceptions(trusted);
        let rules: Vec<Value> = self.rules().collect();
        let room = limit.saturating_sub(tail.len()).max(1);
        rules
            .chunks(room)
            .map(|chunk| Value::Array(chunk.iter().chain(&tail).cloned().collect()))
            .collect()
    }

    fn exceptions(&self, trusted: &[String]) -> Vec<Value> {
        let mut tail: Vec<Value> = self
            .allow
            .iter()
            .flat_map(|r| r.webkit("ignore-previous-rules"))
            .collect();
        if !trusted.is_empty() {
            let mut trigger = json!({ "url-filter": ".*" });
            domains(&mut trigger, trusted, &[]);
            tail.push(json!({ "trigger": trigger, "action": { "type": "ignore-previous-rules" } }));
        }
        tail
    }

    fn rules(&self) -> impl Iterator<Item = Value> {
        let hide = self.hide.iter().filter_map(|hide| {
            // `if-domain` и `unless-domain` вместе нельзя, такое правило лучше не применять нигде лишнего.
            let on: Vec<String> = hide
                .on
                .iter()
                .filter(|d| !hide.not_on.contains(d))
                .cloned()
                .collect();
            if on.is_empty() && !hide.on.is_empty() || !plain(&on) || !plain(&hide.not_on) {
                return None;
            }
            let mut trigger = json!({ "url-filter": ".*" });
            domains(&mut trigger, &on, &hide.not_on);
            Some(json!({ "trigger": trigger, "action": { "type": "css-display-none", "selector": hide.selector } }))
        });
        hide.chain(self.block.iter().flat_map(|r| r.webkit("block")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PAGE: &str = "https://news.example/story";

    fn hit(rules: &str, url: &str) -> bool {
        Blocker::parse(rules).check(url, PAGE, "script")
    }

    #[test]
    fn domain_rules() {
        assert!(hit("||ads.net^", "https://ads.net/a.js"));
        assert!(hit("||ads.net^", "https://cdn.ads.net/a.js"));
        assert!(hit("||ads.net^", "https://www.ads.net:8080/a.js"));
        assert!(hit("||www.ads.net^", "https://www.ads.net/a.js"));
        assert!(!hit("||ads.net^", "https://badads.net/a.js"));
        assert!(!hit("||ads.net^", "https://ads.net.evil.com/a.js"));
        assert!(!hit("||ads.net^", "https://ok.com/?u=ads.net/"));
        assert!(hit("||ads.net/banner", "https://x.ads.net/banner/1.js"));
        assert!(!hit("||ads.net/banner", "https://ads.net/logo.js"));
    }

    #[test]
    fn patterns_and_anchors() {
        assert!(hit("/banner/*/ad", "https://ok.com/banner/300/ad.js"));
        assert!(!hit("/banner/*/ad", "https://ok.com/banner/logo.js"));
        assert!(hit("|https://ok.com/ad", "https://ok.com/ad.js"));
        assert!(!hit(
            "|https://ok.com/ad",
            "https://no.com/?https://ok.com/ad"
        ));
        assert!(hit("ad.js|", "https://ok.com/ad.js"));
        assert!(!hit("ad.js|", "https://ok.com/ad.json"));
        assert!(hit("/track^", "https://ok.com/track"));
        assert!(hit("/track^", "https://ok.com/track?x"));
        assert!(!hit("/track^", "https://ok.com/tracker"));
    }

    #[test]
    fn options() {
        assert!(!hit("||ads.net^$image", "https://ads.net/a.js"));
        assert!(!hit("||ads.net^$~script", "https://ads.net/a.js"));
        assert!(hit("||ads.net^$third-party", "https://ads.net/a.js"));
        assert!(!hit(
            "||news.example^$third-party",
            "https://cdn.news.example/a.js"
        ));
        assert!(hit(
            "||ads.net^$domain=news.example",
            "https://ads.net/a.js"
        ));
        assert!(!hit("||ads.net^$domain=other.com", "https://ads.net/a.js"));
        assert!(!hit(
            "||ads.net^$domain=~news.example",
            "https://ads.net/a.js"
        ));
        let unknown = Blocker::parse("||ads.net^$redirect=noop.js");
        assert_eq!((unknown.len(), unknown.skipped()), (0, 1));
    }

    #[test]
    fn exceptions_win() {
        assert!(!hit(
            "||ads.net^\n@@||ads.net/ok.js",
            "https://ads.net/ok.js"
        ));
        assert!(hit(
            "||ads.net^\n@@||ads.net/ok.js",
            "https://ads.net/bad.js"
        ));
    }

    #[test]
    fn a_rule_never_blocks_everything() {
        for rule in ["*", "||", "^", "|", "||^", "$script"] {
            assert!(!hit(rule, "https://ok.com/a.js"), "{rule}");
        }
    }

    #[test]
    fn stars_do_not_explode() {
        let rule = format!("{}b", "a*".repeat(40));
        assert!(!hit(&rule, &format!("https://ok.com/{}", "a".repeat(4000))));
    }

    #[test]
    fn hiding() {
        let b = Blocker::parse(
            "##.ad\nnews.example##.promo\nother.com##.x\n#@#.gone\n##.gone\n##.keep\nnews.example#@#.keep",
        );
        assert_eq!(b.hidden(PAGE), [".ad", ".promo"]);
        assert_eq!(b.hidden("https://sub.other.com/"), [".ad", ".x", ".keep"]);
    }

    #[test]
    fn webkit_json() {
        let b = Blocker::parse(
            "||ads.net^$script,third-party\n@@||ads.net/ok.js$script\nnews.example##.ad\n||реклама.рф^",
        );
        let lists = b.webkit_rules(&["trusted.org".into()], 50_000);
        assert_eq!(lists.len(), 1);
        let rules = lists[0].as_array().unwrap();
        assert_eq!(rules.len(), 4);
        assert_eq!(rules[0]["action"]["selector"], ".ad");
        assert_eq!(rules[0]["trigger"]["if-domain"][0], "*news.example");
        assert_eq!(
            rules[1]["trigger"]["url-filter"],
            "^[^:]+:(//)?([^/]+\\.)?ads\\.net[^a-z0-9_.%-]"
        );
        assert_eq!(rules[1]["trigger"]["load-type"][0], "third-party");
        assert_eq!(rules[2]["action"]["type"], "ignore-previous-rules");
        assert_eq!(rules[3]["trigger"]["if-domain"][0], "*trusted.org");
    }

    #[test]
    fn webkit_gets_only_plain_domains() {
        let text = "google.*##.a\n||a.net^$domain=google.*\n||ok.net^$script,domain=b.com";
        let compiled = compile(text, 100);
        let chunk: Value = serde_json::from_str(compiled.lines().nth(1).unwrap()).unwrap();
        assert_eq!(chunk.as_array().unwrap().len(), 1);
        assert_eq!(compile("! пусто", 100).lines().count(), 1);
    }

    /// Быстрый путь для iPhone обязан давать те же правила, что и обычный.
    #[test]
    fn compiled_text_equals_the_rules() {
        let text = "##.a\nb.com##.b\n||a.net^$script\n||b.net^\n||c.net^$image\n@@||a.net/ok\n/x/$redirect=y";
        for limit in [1, 3, 4, 100] {
            let compiled = compile(text, limit);
            let mut lines = compiled.lines();
            let summary: Value = serde_json::from_str(lines.next().unwrap()).unwrap();
            let blocker = Blocker::parse(text);
            assert_eq!(summary["rules"], blocker.len());
            assert_eq!(summary["skipped"], blocker.skipped());
            let lists: Vec<Value> = lines.map(|l| serde_json::from_str(l).unwrap()).collect();
            assert_eq!(lists, blocker.webkit_rules(&[], limit), "{limit}");
        }
    }

    #[test]
    fn webkit_chunks_repeat_exceptions() {
        let b = Blocker::parse(
            "||a.net^$script\n||b.net^$script\n||c.net^$script\n@@||a.net/ok$script",
        );
        let lists = b.webkit_rules(&[], 3);
        assert_eq!(lists.len(), 2);
        for list in lists {
            let rules = list.as_array().unwrap();
            assert!(rules.len() <= 3);
            assert_eq!(
                rules.last().unwrap()["action"]["type"],
                "ignore-previous-rules"
            );
        }
    }

    #[test]
    fn typeless_rules_spare_the_page_itself() {
        let rules = Blocker::parse("||ads.net^").webkit_rules(&[], 100);
        let rules = rules[0].as_array().unwrap();
        assert_eq!(rules.len(), 2);
        assert!(
            !rules[0]["trigger"]["resource-type"]
                .as_array()
                .unwrap()
                .contains(&json!("document"))
        );
        assert_eq!(rules[1]["trigger"]["load-context"][0], "child-frame");
    }
}
