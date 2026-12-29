//! Подсказки умной строки: открытые вкладки, история, адрес, поиск.

use crate::address::{Intent, classify, host, swap_layout};
use serde::Serialize;
use std::collections::HashSet;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Open,
    Search,
    Tab,
    History,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Suggestion {
    pub kind: Kind,
    pub title: String,
    pub url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tab: Option<u32>,
}

pub struct Candidate<'a> {
    pub tab: Option<u32>,
    pub title: &'a str,
    pub url: &'a str,
    pub visits: u32,
    pub last: u64,
}

const DAY: f64 = 86_400_000.0;
const COMMON_TOPS: [&str; 12] = [
    "com", "org", "net", "ru", "kz", "io", "dev", "app", "ua", "by", "uz", "me",
];

/// Насколько хорошо запрос подходит. Каждое слово запроса обязано где-то найтись.
fn text_score(query: &str, title: &str, host: &str, url: &str) -> Option<f64> {
    let mut total = 0.0;
    let mut words = 0.0;
    for word in query.split_whitespace() {
        let score = if host.starts_with(word) {
            100.0
        } else if title
            .split(|c: char| !c.is_alphanumeric())
            .any(|t| t.starts_with(word))
        {
            75.0
        } else if host.contains(word) || title.contains(word) {
            45.0
        } else if url.contains(word) {
            20.0
        } else {
            return None;
        };
        total += score;
        words += 1.0;
    }
    (words > 0.0).then_some(total / words)
}

pub fn suggest(input: &str, candidates: &[Candidate], now: u64, limit: usize) -> Vec<Suggestion> {
    let text = input.trim();
    if text.is_empty() {
        return vec![];
    }
    let query = text.to_lowercase();
    let swapped = swap_layout(text);
    let mut scored: Vec<(f64, &Candidate)> = candidates
        .iter()
        .filter_map(|c| {
            let (title, host, url) = (c.title.to_lowercase(), host(c.url), c.url.to_lowercase());
            let direct = text_score(&query, &title, &host, &url);
            let other = swapped
                .as_deref()
                // Одна-две буквы в чужой раскладке дают слишком много случайных совпадений.
                .filter(|s| s.chars().count() > 2)
                .and_then(|s| text_score(s, &title, &host, &url))
                .map(|s| s * 0.8);
            let base = direct.into_iter().chain(other).reduce(f64::max)?;
            let age = now.saturating_sub(c.last) as f64 / DAY;
            let habit = f64::from(c.visits + 1).ln() * 10.0 + 30.0 * 0.5_f64.powf(age / 7.0);
            Some((base + habit + if c.tab.is_some() { 15.0 } else { 0.0 }, c))
        })
        .collect();
    scored.sort_by(|a, b| b.0.total_cmp(&a.0));

    let search = |q: &str| Suggestion {
        kind: Kind::Search,
        title: q.into(),
        url: String::new(),
        tab: None,
    };
    let open = |url: String| Suggestion {
        kind: Kind::Open,
        title: host(&url),
        url,
        tab: None,
    };
    // Первая строка — ровно то, что случится по нажатию «Ввод».
    let mut out = vec![match classify(text) {
        Intent::Open(url) => open(url),
        Intent::Search(q) => search(&q),
    }];
    if let Some(Intent::Open(url)) = swapped.as_deref().map(classify)
        && out[0].kind == Kind::Search
        && host(&url)
            .rsplit('.')
            .next()
            .is_some_and(|t| COMMON_TOPS.contains(&t))
    {
        out.push(open(url));
    }
    let mut seen: HashSet<&str> = HashSet::new();
    for (_, c) in scored {
        if out.len() >= limit {
            break;
        }
        if seen.insert(c.url) {
            out.push(Suggestion {
                kind: if c.tab.is_some() {
                    Kind::Tab
                } else {
                    Kind::History
                },
                title: if c.title.is_empty() {
                    host(c.url)
                } else {
                    c.title.into()
                },
                url: c.url.into(),
                tab: c.tab,
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn past(title: &'static str, url: &'static str, visits: u32, last: u64) -> Candidate<'static> {
        Candidate {
            tab: None,
            title,
            url,
            visits,
            last,
        }
    }

    #[test]
    fn first_row_is_what_enter_does() {
        assert_eq!(suggest("example.com", &[], 0, 6)[0].kind, Kind::Open);
        assert_eq!(suggest("пример", &[], 0, 6)[0].kind, Kind::Search);
        assert!(suggest("  ", &[], 0, 6).is_empty());
    }

    #[test]
    fn habit_and_recency_rank() {
        let now = 100 * DAY as u64;
        let list = [
            past("Горы осенью", "https://a.example/", 1, 0),
            past("Горы зимой", "https://b.example/", 30, now),
        ];
        assert_eq!(suggest("горы", &list, now, 6)[1].url, "https://b.example/");
    }

    #[test]
    fn every_word_must_match() {
        let list = [past("Горы осенью", "https://a.example/", 1, 0)];
        assert_eq!(suggest("горы осень", &list, 0, 6).len(), 2);
        assert_eq!(suggest("горы море", &list, 0, 6).len(), 1);
    }

    #[test]
    fn wrong_layout_still_finds() {
        let list = [past("Погода", "https://pogoda.example/", 1, 0)];
        assert_eq!(suggest("gjujlf", &list, 0, 6)[1].title, "Погода");
        assert_eq!(suggest("зщпщвф", &list, 0, 6)[1].title, "Погода");
        assert_eq!(
            suggest("нщгегиуюсщь", &[], 0, 6)[1].url,
            "https://youtube.com/"
        );
    }

    #[test]
    fn duplicates_collapse_into_the_tab() {
        let list = [
            past("Горы", "https://a.example/", 1, 0),
            Candidate {
                tab: Some(7),
                title: "Горы",
                url: "https://a.example/",
                visits: 1,
                last: 0,
            },
        ];
        let out = suggest("горы", &list, 0, 6);
        assert_eq!(out.len(), 2);
        assert_eq!(out[1].tab, Some(7));
    }
}
