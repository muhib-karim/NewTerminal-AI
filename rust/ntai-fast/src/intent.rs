#![forbid(unsafe_code)]

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IntentResult {
    pub category: &'static str,
    pub is_model_query: bool,
    pub score_milli: u32,
    pub matched_keywords: Vec<&'static str>,
}

fn tokenize_words_lower(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    for ch in text.chars() {
        if ch.is_ascii_alphanumeric() {
            cur.push(ch.to_ascii_lowercase());
        } else if !cur.is_empty() {
            out.push(std::mem::take(&mut cur));
        }
    }
    if !cur.is_empty() {
        out.push(cur);
    }
    out
}

pub fn is_model_query(text: &str) -> bool {
    let words = tokenize_words_lower(text);
    if words.is_empty() {
        return false;
    }

    // Rule 1: \b(what|which|tell me|show me)\b.*\b(ai model|llm|language model)\b
    let mut q_pos = None;
    for i in 0..words.len() {
        if words[i] == "what"
            || words[i] == "which"
            || (i + 1 < words.len() && (words[i] == "tell" || words[i] == "show") && words[i + 1] == "me")
        {
            q_pos = Some(i);
            break;
        }
    }
    if let Some(qp) = q_pos {
        for j in qp..words.len() {
            if words[j] == "llm" {
                return true;
            }
            if j + 1 < words.len()
                && (words[j] == "ai" || words[j] == "language")
                && words[j + 1] == "model"
            {
                return true;
            }
        }
    }

    // Rule 2: \b(what|which)\b.*\bmodel\s+(are you|do you|you are|you use|am i)\b
    // Rule 3: \b(what|which)\b.*\bmodel\s+is\s+(this|running)\s*\??\s*$
    let ww_pos = words.iter().position(|w| w == "what" || w == "which");
    if let Some(wp) = ww_pos {
        for j in wp..words.len() {
            if words[j] == "model" && j + 2 < words.len() {
                let a = words[j + 1].as_str();
                let b = words[j + 2].as_str();
                if matches!(
                    (a, b),
                    ("are", "you")
                        | ("do", "you")
                        | ("you", "are")
                        | ("you", "use")
                        | ("am", "i")
                ) {
                    return true;
                }
                if a == "is" && matches!(b, "this" | "running") && j + 3 == words.len() {
                    return true;
                }
            }
        }
    }

    false
}

pub fn detect_intent(query: &str) -> IntentResult {
    if is_model_query(query) {
        return IntentResult {
            category: "model_query",
            is_model_query: true,
            score_milli: 1000,
            matched_keywords: vec!["model"],
        };
    }

    let words = tokenize_words_lower(query);
    if words.is_empty() {
        return IntentResult {
            category: "general",
            is_model_query: false,
            score_milli: 0,
            matched_keywords: Vec::new(),
        };
    }

    const CATEGORIES: &[(&str, &[&str])] = &[
        (
            "git",
            &[
                "git", "branch", "commit", "merge", "rebase", "stash", "diff", "clone", "push",
                "pull", "checkout", "repo", "repository", "tag",
            ],
        ),
        (
            "disk",
            &[
                "disk", "drive", "storage", "partition", "volume", "space", "df", "du", "free",
            ],
        ),
        (
            "process",
            &[
                "process", "processes", "cpu", "memory", "ram", "pid", "kill", "task", "running",
                "top",
            ],
        ),
        (
            "network",
            &[
                "network", "ip", "port", "ports", "dns", "ping", "socket", "http", "url", "wifi",
                "firewall", "connection", "connections", "curl", "download",
            ],
        ),
        (
            "service",
            &["service", "services", "daemon", "systemd", "restart", "status"],
        ),
        (
            "archive",
            &["zip", "unzip", "tar", "gzip", "archive", "compress", "extract"],
        ),
        (
            "package",
            &["npm", "pip", "cargo", "dotnet", "nuget", "winget", "brew", "apt", "package", "module"],
        ),
        (
            "filesystem",
            &[
                "file", "files", "folder", "folders", "directory", "directories", "dir", "path",
                "copy", "move", "rename", "find", "search", "list", "create", "read", "delete",
                "size", "large", "extension",
            ],
        ),
        (
            "system",
            &[
                "system", "os", "uptime", "hostname", "user", "whoami", "env", "environment",
                "date", "time", "version", "hardware", "laptop", "machine",
            ],
        ),
    ];

    let mut best_cat = "general";
    let mut best_hits: Vec<&'static str> = Vec::new();

    for &(cat, keywords) in CATEGORIES {
        let mut hits = Vec::new();
        for &kw in keywords {
            if words.iter().any(|w| w == kw) {
                hits.push(kw);
            }
        }
        if hits.len() > best_hits.len() {
            best_cat = cat;
            best_hits = hits;
        }
    }

    if best_hits.is_empty() {
        IntentResult {
            category: "general",
            is_model_query: false,
            score_milli: 0,
            matched_keywords: Vec::new(),
        }
    } else {
        let denom = words.len().max(1) as u32;
        let score = ((best_hits.len() as u32) * 1000 / denom).min(1000);
        IntentResult {
            category: best_cat,
            is_model_query: false,
            score_milli: score,
            matched_keywords: best_hits,
        }
    }
}

pub fn format_intent(res: &IntentResult) -> String {
    let mq = if res.is_model_query { "1" } else { "0" };
    let kws = res.matched_keywords.join(",");
    format!("{}|{}|{}|{}", res.category, mq, res.score_milli, kws)
}

pub fn clean_command(response: &str) -> String {
    if response.is_empty() {
        return String::new();
    }
    let normalized = response.replace("\r\n", "\n");
    let text = normalized.trim();
    if text.is_empty() {
        return String::new();
    }

    // Fenced code block: (?s)```[^\n`]*\n(.*?)(\n```|$)
    if let Some(fence_pos) = text.find("```") {
        let after_ticks = &text[fence_pos + 3..];
        if let Some(nl_pos) = after_ticks.find('\n') {
            let header = &after_ticks[..nl_pos];
            if !header.contains('`') {
                let body = &after_ticks[nl_pos + 1..];
                let inner = if let Some(close_pos) = body.find("\n```") {
                    &body[..close_pos]
                } else {
                    body
                };
                return inner.trim().to_string();
            }
        }
    }

    // Inline backticks: ^`{1,3}([^`]+)`{1,3}$
    let leading_ticks = text.bytes().take_while(|&b| b == b'`').count();
    if (1..=3).contains(&leading_ticks) {
        let rest = &text[leading_ticks..];
        let trailing_ticks = rest.bytes().rev().take_while(|&b| b == b'`').count();
        if (1..=3).contains(&trailing_ticks) && rest.len() > trailing_ticks {
            let middle = &rest[..rest.len() - trailing_ticks];
            if !middle.is_empty() && !middle.contains('`') {
                return middle.trim().to_string();
            }
        }
    }

    // Strip any bare ``` lines
    let mut kept = Vec::new();
    for line in text.split('\n') {
        if !line.trim().starts_with("```") {
            kept.push(line);
        }
    }
    kept.join("\n").trim().to_string()
}


pub fn detect_intent_batch(batch_nul_separated: &str) -> String {
    if batch_nul_separated.is_empty() {
        return String::new();
    }
    let mut out = String::with_capacity(batch_nul_separated.len() / 2);
    for (idx, q) in batch_nul_separated.split('\0').enumerate() {
        if idx > 0 {
            out.push('\0');
        }
        let res = detect_intent(q);
        out.push_str(&format_intent(&res));
    }
    out
}
