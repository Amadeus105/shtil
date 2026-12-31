//! Сводка по списку фильтров: `curl -s https://easylist.to/easylist/easylist.txt | cargo run --release --example lists`

use std::io::Read;
use std::time::Instant;

fn main() {
    let mut text = String::new();
    std::io::stdin()
        .read_to_string(&mut text)
        .expect("список в UTF-8");
    let start = Instant::now();
    let out = shtil::blocker::compile(&text, 30_000);
    println!(
        "{}, частей {}, {} КБ, {:?}",
        out.lines().next().unwrap_or_default(),
        out.lines().count() - 1,
        out.len() / 1024,
        start.elapsed()
    );
    let blocker = shtil::blocker::Blocker::parse(&text);
    let page = "https://news.example/";
    let urls = [
        (
            "https://securepubads.g.doubleclick.net/tag/js/gpt.js",
            "script",
        ),
        (
            "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js",
            "script",
        ),
        ("https://news.example/app.js", "script"),
        (
            "https://cdnjs.cloudflare.com/ajax/libs/jquery/3.7.1/jquery.min.js",
            "script",
        ),
        (
            "https://upload.wikimedia.org/wikipedia/commons/a/a9/Example.jpg",
            "image",
        ),
    ];
    let start = Instant::now();
    for (url, kind) in urls {
        println!(
            "{} {url}",
            if blocker.check(url, page, kind) {
                "блок   "
            } else {
                "пропуск"
            }
        );
    }
    println!("пять проверок за {:?}", start.elapsed());
}
