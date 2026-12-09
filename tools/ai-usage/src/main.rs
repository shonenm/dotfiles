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
use std::os::unix::process::CommandExt;
use std::process::{Command, ExitCode, Stdio};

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

/// 親の timeout (2.5s〜6s) に巻き込まれないよう別プロセスグループで裏更新を起動する。
fn spawn_refresh(name: &str) {
    let Ok(exe) = std::env::current_exe() else {
        return;
    };
    let mut cmd = Command::new(exe);
    cmd.args([name, "--refresh"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .process_group(0);
    let _ = cmd.spawn();
}

fn refresh(p: &dyn Provider) {
    let cache_path = p.cache_path();
    let fail = cache::fail_path(&cache_path);
    let lock_path = format!("{}.refresh.lock", cache_path.display());

    let Ok(Some(_guard)) = authstore::try_lock(&lock_path) else {
        return;
    };
    if cache::is_fresh(&cache_path, p.cache_ttl()) {
        return;
    }
    match p.fetch() {
        Ok(u) => {
            cache::write_line(&cache_path, &p.to_cache(&u));
            cache::remove(&fail);
        }
        Err(_) => {
            cache::touch(&fail);
        }
    }
}

fn run(name: &str, p: &dyn Provider) {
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

    // 2. 取得が遅い provider (agy) は stale-while-revalidate + detached 裏更新。
    //    呼び出し元の timeout (2.5s〜6s) で毎回中断されるのを防ぐ。
    if p.async_refresh() && std::env::var("AI_USAGE_SYNC").as_deref() != Ok("1") {
        let stale = cache::read_line(&cache_path).and_then(|line| p.from_cache(&line));
        if !cache::is_fresh(&fail, p.fail_ttl()) {
            spawn_refresh(name);
        }
        match stale {
            Some(u) => print_usage(p, &u),
            None => print_na(p),
        }
        return;
    }

    // 3. 直近失敗のバックオフ中なら再試行せず placeholder
    if cache::is_fresh(&fail, p.fail_ttl()) {
        print_na(p);
        return;
    }

    // 4. 取得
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
    let is_refresh = std::env::args().nth(2).as_deref() == Some("--refresh");
    match providers_for(&name) {
        Some(ps) => {
            for p in &ps {
                if is_refresh {
                    refresh(&**p);
                } else {
                    run(&name, &**p);
                }
            }
            ExitCode::SUCCESS
        }
        None => {
            eprintln!("usage: ai-usage <claude|codex|gemini|agy|cursor|grok>");
            ExitCode::FAILURE
        }
    }
}
