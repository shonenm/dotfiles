// ai-usage — tmux status-right の usage widget を 1 binary に統合。
//   usage: ai-usage <claude|codex|gemini|agy|cursor|grok>
//   出力は bash 版と bit 互換の US(0x1f) 区切りレコード。失敗しても exit 0 で
//   placeholder を出し、呼び出し側 (tmux/sidebar) を絶対に壊さない (fail-open)。

mod authstore;
mod cache;
mod http;
mod providers;
mod render;

use providers::{Provider, Usage};
use std::process::ExitCode;

fn providers_for(name: &str) -> Option<Vec<Box<dyn Provider>>> {
    match name {
        // claude はアカウントごとに 1 provider
        "claude" => Some(
            providers::claude::Claude::accounts()
                .into_iter()
                .map(|c| Box::new(c) as Box<dyn Provider>)
                .collect(),
        ),
        "codex" => Some(vec![Box::new(providers::codex::Codex)]),
        "gemini" => Some(vec![Box::new(providers::gemini::Gemini)]),
        "agy" => Some(vec![Box::new(providers::agy::Agy)]),
        "cursor" => Some(vec![Box::new(providers::cursor::Cursor)]),
        "grok" => Some(vec![Box::new(providers::grok::Grok)]),
        _ => None,
    }
}

fn print_usage(p: &dyn Provider, u: &Usage) {
    let (default_a, default_b) = p.labels();
    let (la, lb) = match &u.labels {
        Some((a, b)) => (a.as_str(), b.as_deref()),
        None => (default_a, Some(default_b)),
    };
    println!("{}", render::record(p.icon(), la, u.a_pct, &u.a_reset));
    if let Some(lb) = lb {
        println!("{}", render::record(p.icon(), lb, u.b_pct, &u.b_reset));
    }
    for (label, pct, reset) in &u.extra {
        println!("{}", render::record(p.icon(), label, *pct, reset));
    }
}

fn print_na(p: &dyn Provider) {
    println!("{}", render::na_line(p.icon()));
}

fn run(p: &dyn Provider) {
    let cache_path = p.cache_path();
    let fail = cache::fail_path(&cache_path);

    // 1. cache 有効なら cache から
    if cache::is_fresh(&cache_path, p.cache_ttl())
        && let Some(line) = cache::read_line(&cache_path)
        && let Some(u) = p.from_cache(&line)
    {
        print_usage(p, &u);
        return;
    }

    // 2. 直近失敗のバックオフ中なら再試行せず placeholder
    if cache::is_fresh(&fail, p.fail_ttl()) {
        print_na(p);
        return;
    }

    // 3. 取得
    match p.fetch() {
        Ok(u) => {
            cache::write_line(&cache_path, &p.to_cache(&u));
            cache::remove(&fail);
            print_usage(p, &u);
        }
        Err(_) => {
            cache::touch(&fail);
            print_na(p);
        }
    }
}

fn main() -> ExitCode {
    let name = std::env::args().nth(1).unwrap_or_default();
    match providers_for(&name) {
        Some(ps) => {
            for p in &ps {
                run(&**p);
            }
            ExitCode::SUCCESS
        }
        None => {
            eprintln!("usage: ai-usage <claude|codex|gemini|agy|cursor|grok>");
            ExitCode::FAILURE
        }
    }
}
