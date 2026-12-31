//! Разбор того, что человек ввёл в строку: адрес это или поисковый запрос.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Intent {
    Open(String),
    Search(String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Engine {
    #[default]
    Duckduckgo,
    Google,
    Yandex,
}

impl Engine {
    pub fn search_url(self, query: &str) -> String {
        let base = match self {
            Engine::Duckduckgo => "https://duckduckgo.com/?q=",
            Engine::Google => "https://www.google.com/search?q=",
            Engine::Yandex => "https://yandex.ru/search/?text=",
        };
        format!("{base}{}", encode(query))
    }
}

fn encode(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for byte in text.bytes() {
        match byte {
            b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(byte as char)
            }
            b' ' => out.push('+'),
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

/// Открываем только http и https. `javascript:`, `data:` и `file:` из строки
/// никогда не выполняются, а уходят в поиск как обычный текст.
pub fn classify(input: &str) -> Intent {
    let text = input.trim();
    let search = || Intent::Search(text.to_string());
    if text.is_empty() || text.contains(char::is_whitespace) {
        return search();
    }
    if let Some((scheme, rest)) = text.split_once("://") {
        let scheme = scheme.to_ascii_lowercase();
        if (scheme == "http" || scheme == "https") && valid_authority(authority(rest), true) {
            return Intent::Open(normalize(&scheme, rest));
        }
        return search();
    }
    let auth = authority(text);
    if !valid_authority(auth, false) {
        return search();
    }
    let scheme = if is_local(split_port(auth).0) {
        "http"
    } else {
        "https"
    };
    Intent::Open(normalize(scheme, text))
}

/// Безопасен ли готовый адрес, который пришёл от страницы, а не от человека.
///
/// Имя сайта здесь не проверяем: WebKit его уже разобрал. Если отказать странице,
/// которая открылась, в строке адреса останется прежний сайт, а это готовая подделка.
pub fn is_web_url(url: &str) -> bool {
    url.split_once("://").is_some_and(|(scheme, rest)| {
        matches!(scheme.to_ascii_lowercase().as_str(), "http" | "https")
            && !url.contains(|c: char| c.is_whitespace() || c.is_control())
            && !host(url).is_empty()
            && !authority(rest).contains('\\')
    })
}

/// Только схема и сайт, без пути.
pub fn origin(url: &str) -> String {
    match url.split_once("://") {
        Some((scheme, rest)) => format!("{scheme}://{}/", authority(rest)),
        None => url.to_string(),
    }
}

fn authority(rest: &str) -> &str {
    &rest[..rest.find(['/', '?', '#']).unwrap_or(rest.len())]
}

fn split_port(auth: &str) -> (&str, Option<&str>) {
    // В адресе IPv6 двоеточия есть и внутри скобок.
    if auth.ends_with(']') {
        return (auth, None);
    }
    match auth.rsplit_once(':') {
        Some((host, port)) => (host, Some(port)),
        None => (auth, None),
    }
}

fn normalize(scheme: &str, rest: &str) -> String {
    let auth = authority(rest);
    let tail = &rest[auth.len()..];
    let slash = if tail.starts_with('/') { "" } else { "/" };
    format!("{scheme}://{}{slash}{tail}", auth.to_lowercase())
}

fn is_ipv4(host: &str) -> bool {
    host.split('.').count() == 4 && host.split('.').all(|p| p.parse::<u8>().is_ok())
}

fn is_local(host: &str) -> bool {
    host.eq_ignore_ascii_case("localhost") || is_ipv4(host)
}

fn valid_authority(auth: &str, explicit_scheme: bool) -> bool {
    let (host, port) = split_port(auth);
    if port.is_some_and(|p| p.parse::<u16>().is_err()) {
        return false;
    }
    if is_local(host) {
        return true;
    }
    let labels: Vec<&str> = host.split('.').collect();
    let clean = labels.iter().all(|l| {
        !l.is_empty()
            && !l.starts_with('-')
            && !l.ends_with('-')
            && l.chars().all(|c| c.is_alphanumeric() || c == '-')
    });
    if !clean {
        return false;
    }
    let top = labels[labels.len() - 1];
    let top_ok = top.chars().count() >= 2 && !top.chars().all(|c| c.is_ascii_digit());
    top_ok && (labels.len() > 1 || explicit_scheme)
}

/// Хост без `www.` и порта, в нижнем регистре.
pub fn host(url: &str) -> String {
    let rest = url.split_once("://").map_or(url, |(_, r)| r);
    let auth = authority(rest);
    let auth = auth.rsplit_once('@').map_or(auth, |(_, h)| h);
    let host = split_port(auth).0.to_lowercase();
    host.strip_prefix("www.")
        .map(str::to_string)
        .unwrap_or(host)
}

/// Домен, который покупают целиком: `news.bbc.co.uk` → `bbc.co.uk`.
/// Короткий список вместо полного Public Suffix List.
pub fn site(host: &str) -> &str {
    if is_ipv4(host) {
        return host;
    }
    let dots: Vec<usize> = host.match_indices('.').map(|(i, _)| i).collect();
    if dots.len() < 2 {
        return host;
    }
    let last_two = &host[dots[dots.len() - 2] + 1..];
    let (second, top) = last_two.split_once('.').unwrap_or((last_two, ""));
    let shared =
        top.len() == 2 && matches!(second, "co" | "com" | "org" | "net" | "gov" | "edu" | "ac");
    match (shared, dots.len()) {
        (false, _) => last_two,
        (true, 2) => host,
        (true, n) => &host[dots[n - 3] + 1..],
    }
}

const RU: &str = "йцукенгшщзхъфывапролджэячсмитьбю.ё";
const EN: &str = "qwertyuiop[]asdfghjkl;'zxcvbnm,./`";

/// Исправляет забытую раскладку: `нщгегиу` → `youtube`, `gjujlf` → `погода`.
pub fn swap_layout(text: &str) -> Option<String> {
    let lower = text.to_lowercase();
    let cyrillic = lower.chars().any(|c| matches!(c, 'а'..='я' | 'ё'));
    let latin = lower.chars().any(|c| c.is_ascii_lowercase());
    let (from, to) = match (cyrillic, latin) {
        (true, false) => (RU, EN),
        (false, true) => (EN, RU),
        _ => return None,
    };
    let swapped = lower
        .chars()
        .map(|c| {
            from.chars()
                .position(|f| f == c)
                .and_then(|i| to.chars().nth(i))
                .unwrap_or(c)
        })
        .collect();
    Some(swapped)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn open(s: &str) -> Intent {
        Intent::Open(s.into())
    }

    #[test]
    fn addresses_open() {
        for (input, url) in [
            ("example.com", "https://example.com/"),
            ("  Example.COM/Path?q=A ", "https://example.com/Path?q=A"),
            ("example.com?q=1", "https://example.com/?q=1"),
            ("http://example.com", "http://example.com/"),
            ("localhost:3000/app", "http://localhost:3000/app"),
            ("192.168.0.1", "http://192.168.0.1/"),
            ("почта.рф", "https://почта.рф/"),
        ] {
            assert_eq!(classify(input), open(url), "{input}");
        }
    }

    #[test]
    fn everything_else_searches() {
        for input in [
            "погода завтра",
            "3.14",
            "и.т.д",
            "me@mail.com",
            "rust",
            "a..b",
            "example.com:99999",
            "javascript:alert(1)",
            "javascript://example.com/%0aalert(1)",
            "data:text/html,hi",
            "file:///etc/passwd",
            "https://",
            "http://ex ample.com",
        ] {
            assert!(matches!(classify(input), Intent::Search(_)), "{input}");
        }
    }

    #[test]
    fn page_urls_are_gated() {
        assert!(is_web_url("https://example.com/a"));
        assert!(!is_web_url("javascript:alert(1)"));
        assert!(!is_web_url("data://example.com/"));
    }

    #[test]
    fn hosts_and_sites() {
        assert_eq!(host("https://www.Example.com:8080/x"), "example.com");
        assert_eq!(host("https://user:pw@evil.com/"), "evil.com");
        assert_eq!(site("a.b.example.com"), "example.com");
        assert_eq!(site("news.bbc.co.uk"), "bbc.co.uk");
        assert_eq!(site("bbc.co.uk"), "bbc.co.uk");
        assert_eq!(site("10.0.0.1"), "10.0.0.1");
    }

    #[test]
    fn layout_is_fixed_both_ways() {
        assert_eq!(swap_layout("нщгегиу").as_deref(), Some("youtube"));
        assert_eq!(swap_layout("нщгегиуюсщь").as_deref(), Some("youtube.com"));
        assert_eq!(swap_layout("gjujlf").as_deref(), Some("погода"));
        assert_eq!(swap_layout("mixедный"), None);
        assert_eq!(swap_layout("123"), None);
    }

    #[test]
    fn queries_are_encoded() {
        assert_eq!(
            Engine::Google.search_url("a b&c"),
            "https://www.google.com/search?q=a+b%26c"
        );
        assert!(Engine::Yandex.search_url("я").ends_with("text=%D1%8F"));
    }
}
