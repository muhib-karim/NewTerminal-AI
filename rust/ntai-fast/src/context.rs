#![forbid(unsafe_code)]

use std::collections::HashSet;

fn tokenize_unique(text: &str) -> HashSet<String> {
    let mut set = HashSet::new();
    let mut cur = String::new();
    for ch in text.chars() {
        if ch.is_ascii_alphanumeric() {
            cur.push(ch.to_ascii_lowercase());
        } else if !cur.is_empty() {
            if cur.len() >= 2 {
                set.insert(std::mem::take(&mut cur));
            } else {
                cur.clear();
            }
        }
    }
    if cur.len() >= 2 {
        set.insert(cur);
    }
    set
}

/// Scores history entries for relevance to `query` and `current_path_type`.
///
/// Each entry in `entries` is `(request, command, path_type)` in chronological order
/// (oldest at index 0, newest at index `n - 1`).
///
/// Score formula (exact parity with pure-PowerShell fallback):
/// - Token Jaccard/overlap on Request tokens (weight 0.55)
/// - Token overlap on Command tokens (weight 0.25)
/// - Context PathType match bonus (weight 0.10 when non-empty and equal case-insensitively)
/// - Linear recency bonus `0.10 * ((idx + 1) / n)`
///
/// Returns rounded to 6 decimal places for deterministic cross-runtime parity.
pub fn score_history_entries(
    query: &str,
    current_path_type: &str,
    entries: &[(&str, &str, &str)],
) -> Vec<f64> {
    let n = entries.len();
    if n == 0 {
        return Vec::new();
    }
    let q_tokens = tokenize_unique(query);
    let q_len = q_tokens.len() as f64;
    let cur_pt = current_path_type.trim();

    let mut scores = Vec::with_capacity(n);
    for (idx, &(req, cmd, pt)) in entries.iter().enumerate() {
        let mut score = 0.0_f64;
        if q_len > 0.0 {
            let req_tokens = tokenize_unique(req);
            if !req_tokens.is_empty() {
                let hits = q_tokens.iter().filter(|t| req_tokens.contains(*t)).count() as f64;
                let union = (q_tokens.len() + req_tokens.len()) as f64 - hits;
                if union > 0.0 {
                    score += 0.55 * (hits / union);
                }
            }
            let cmd_tokens = tokenize_unique(cmd);
            if !cmd_tokens.is_empty() {
                let hits = q_tokens.iter().filter(|t| cmd_tokens.contains(*t)).count() as f64;
                score += 0.25 * (hits / q_len);
            }
        }
        if !cur_pt.is_empty() && pt.trim().eq_ignore_ascii_case(cur_pt) {
            score += 0.10;
        }
        score += 0.10 * ((idx + 1) as f64 / n as f64);
        let rounded = (score * 1_000_000.0).round() / 1_000_000.0;
        scores.push(rounded);
    }
    scores
}

pub fn score_history_batch_encoded(
    query: &str,
    current_path_type: &str,
    encoded_entries: &str,
) -> Vec<f64> {
    if encoded_entries.is_empty() {
        return Vec::new();
    }
    let parsed: Vec<(&str, &str, &str)> = encoded_entries
        .split('\0')
        .map(|rec| {
            let mut parts = rec.splitn(3, '\x1f');
            let req = parts.next().unwrap_or("");
            let cmd = parts.next().unwrap_or("");
            let pt = parts.next().unwrap_or("");
            (req, cmd, pt)
        })
        .collect();
    score_history_entries(query, current_path_type, &parsed)
}
