// Antigravity CLI (agy) usage — `agy usage --json` の出力からグループ別クォータを取得。
// 認証・トークン更新・API 変更は agy 本体へ委譲し、ここではパースとキャッシュのみを担う。

use super::{Provider, Reset, Usage, clamp_pct, tmux_cache_path};
use anyhow::{Context, Result, anyhow};
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::Command;

pub struct Agy;

fn find_agy_binary() -> PathBuf {
    if let Ok(p) = std::env::var("AGY_BIN")
        && !p.is_empty()
    {
        return PathBuf::from(p);
    }
    let home = std::env::var("HOME").unwrap_or_default();
    for candidate in [
        "/opt/homebrew/bin/agy".to_string(),
        "/usr/local/bin/agy".to_string(),
        format!("{home}/.local/bin/agy"),
    ] {
        if Path::new(&candidate).is_file() {
            return PathBuf::from(candidate);
        }
    }
    PathBuf::from("agy")
}

/// グループ名またはバケット ID から短いプレフィックスを決める。
fn group_prefix(group_name: &str, buckets: &[Value]) -> String {
    for b in buckets {
        if let Some(id) = b["id"].as_str() {
            if id.starts_with("gemini-") {
                return "gemini".to_string();
            }
            if id.starts_with("3p-") {
                return "3p".to_string();
            }
        }
    }
    let lower = group_name.to_ascii_lowercase();
    if lower.contains("gemini") {
        "gemini".to_string()
    } else if lower.contains("claude") || lower.contains("gpt") {
        "3p".to_string()
    } else {
        lower
            .split_whitespace()
            .next()
            .filter(|s| !s.is_empty())
            .unwrap_or("agy")
            .to_string()
    }
}

fn normalize_reset(raw: Option<&str>) -> Reset {
    let Some(s) = raw.filter(|s| !s.is_empty()) else {
        return Reset::None;
    };
    // 未使用バケットに返る epoch 0 センチネル ("1970-01-01T00:00:00Z") は未開始扱い。
    match s.parse::<jiff::Timestamp>() {
        Ok(ts) if ts.as_second() > 0 => Reset::Iso(s.to_string()),
        _ => Reset::None,
    }
}

/// `agy usage --json` の出力をパースし、全グループの (label, used_pct, reset) を Usage へ詰める。
fn parse_usage_json(v: &Value) -> Option<Usage> {
    let groups = v["command"]["data"]["groups"].as_array()?;
    let mut entries: Vec<(String, i64, Reset)> = Vec::new();

    for group in groups {
        let Some(buckets) = group["buckets"].as_array() else {
            continue;
        };
        let prefix = group_prefix(group["name"].as_str().unwrap_or(""), buckets);

        // 5h (current) → weekly の順に並べて既存プロバイダと表示順を揃える。
        let mut group_rows: Vec<(u8, String, i64, Reset)> = Vec::new();
        for b in buckets {
            let Some(rf) = b["remaining_fraction"].as_f64() else {
                continue;
            };
            let used = clamp_pct(((1.0 - rf).clamp(0.0, 1.0) * 100.0).round() as i64);
            let reset = normalize_reset(b["reset_time"].as_str());
            let win = b["window"].as_str().unwrap_or("");
            let (order, suffix) = match win {
                "5h" => (0, "current"),
                "weekly" => (1, "weekly"),
                other if !other.is_empty() => (2, other),
                _ => continue,
            };
            group_rows.push((order, format!("{prefix} {suffix}"), used, reset));
        }
        group_rows.sort_by_key(|r| r.0);
        for (_, label, pct, reset) in group_rows {
            entries.push((label, pct, reset));
        }
    }

    build_usage(entries)
}

fn build_usage(entries: Vec<(String, i64, Reset)>) -> Option<Usage> {
    let mut it = entries.into_iter();
    let (la, a_pct, a_reset) = it.next()?;
    let (lb, b_pct, b_reset) = match it.next() {
        Some((label, pct, reset)) => (Some(label), pct, reset),
        None => (None, 0, Reset::None),
    };
    let extra: Vec<(String, i64, Reset)> = it.collect();
    Some(Usage {
        a_pct,
        a_reset,
        b_pct,
        b_reset,
        labels: Some((la, lb)),
        extra,
    })
}

impl Provider for Agy {
    fn icon(&self) -> &'static str {
        "\u{f0067}" // 󰁧 (nf-md-atom)
    }

    fn labels(&self) -> (&'static str, &'static str) {
        ("current", "weekly")
    }

    fn cache_path(&self) -> PathBuf {
        tmux_cache_path("agy_usage")
    }

    fn async_refresh(&self) -> bool {
        true
    }

    fn fetch(&self) -> Result<Usage> {
        let bin = find_agy_binary();
        let out = Command::new(&bin)
            .args(["usage", "--json"])
            .output()
            .with_context(|| format!("running {} usage --json", bin.display()))?;
        if !out.status.success() {
            return Err(anyhow!("agy usage failed with {}", out.status));
        }
        let v: Value = serde_json::from_slice(&out.stdout).context("parsing agy usage json")?;
        parse_usage_json(&v).ok_or_else(|| anyhow!("no usable agy quota groups"))
    }

    fn to_cache(&self, u: &Usage) -> String {
        let mut parts = Vec::new();
        if let Some((la, lb)) = &u.labels {
            parts.push(format!("{la}|{}|{}", u.a_pct, u.a_reset.to_field()));
            if let Some(lb) = lb {
                parts.push(format!("{lb}|{}|{}", u.b_pct, u.b_reset.to_field()));
            }
        }
        for (label, pct, reset) in &u.extra {
            parts.push(format!("{label}|{pct}|{}", reset.to_field()));
        }
        parts.join(";")
    }

    fn from_cache(&self, line: &str) -> Option<Usage> {
        if line.is_empty() {
            return None;
        }
        let mut entries = Vec::new();
        for seg in line.split(';') {
            let f: Vec<&str> = seg.split('|').collect();
            if f.len() != 3 || f[0].is_empty() {
                return None;
            }
            let pct: i64 = f[1].parse().ok()?;
            let reset = if f[2].is_empty() {
                Reset::None
            } else {
                Reset::Iso(f[2].to_string())
            };
            entries.push((f[0].to_string(), clamp_pct(pct), reset));
        }
        build_usage(entries)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_real_agy_usage_json() {
        let raw = r#"{
            "status": "SUCCESS",
            "command": {
                "name": "usage",
                "data": {
                    "groups": [
                        {
                            "name": "Gemini Models",
                            "buckets": [
                                {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.9982, "reset_time": "2026-12-16T06:16:55Z"},
                                {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.9929, "reset_time": "2026-12-09T11:16:55Z"}
                            ]
                        },
                        {
                            "name": "Claude and GPT models",
                            "buckets": [
                                {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"},
                                {"id": "3p-5h", "window": "5h", "remaining_fraction": 0.65, "reset_time": "2026-12-09T12:00:00Z"}
                            ]
                        }
                    ]
                }
            }
        }"#;
        let v: Value = serde_json::from_str(raw).unwrap();
        let u = parse_usage_json(&v).unwrap();
        assert_eq!(
            u.labels,
            Some(("gemini current".into(), Some("gemini weekly".into())))
        );
        assert_eq!(u.a_pct, 1);
        assert_eq!(u.a_reset, Reset::Iso("2026-12-09T11:16:55Z".into()));
        assert_eq!(u.b_pct, 0);
        assert_eq!(u.b_reset, Reset::Iso("2026-12-16T06:16:55Z".into()));
        assert_eq!(
            u.extra,
            vec![
                (
                    "3p current".into(),
                    35,
                    Reset::Iso("2026-12-09T12:00:00Z".into()),
                ),
                ("3p weekly".into(), 0, Reset::None),
            ]
        );
    }

    #[test]
    fn cache_roundtrip_multi_group() {
        let p = Agy;
        let u = Usage {
            a_pct: 12,
            a_reset: Reset::Iso("2026-12-09T11:16:55Z".into()),
            b_pct: 4,
            b_reset: Reset::Iso("2026-12-16T06:16:55Z".into()),
            labels: Some(("gemini current".into(), Some("gemini weekly".into()))),
            extra: vec![
                ("3p current".into(), 0, Reset::None),
                ("3p weekly".into(), 20, Reset::Iso("2026-12-16T00:00:00Z".into())),
            ],
        };
        let line = p.to_cache(&u);
        assert_eq!(p.from_cache(&line), Some(u));
    }

    #[test]
    fn rejects_empty_or_malformed_cache() {
        let p = Agy;
        assert_eq!(p.from_cache(""), None);
        assert_eq!(p.from_cache("broken"), None);
        assert_eq!(p.from_cache("gemini current|notnum|"), None);
    }

    #[test]
    fn empty_groups_returns_none() {
        let v: Value = serde_json::from_str(r#"{"command":{"data":{"groups":[]}}}"#).unwrap();
        assert!(parse_usage_json(&v).is_none());
    }
}
