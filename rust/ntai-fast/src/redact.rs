#![forbid(unsafe_code)]

fn is_token_char(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-')
}

fn is_url_cred_char(b: u8) -> bool {
    !b.is_ascii_whitespace() && !matches!(b, b'/' | b'@' | b'"' | b'\'' | b'<' | b'>' | b';')
}

fn is_boundary_before(bytes: &[u8], i: usize) -> bool {
    i == 0 || (!bytes[i - 1].is_ascii_alphanumeric() && bytes[i - 1] != b'_')
}

fn scan_run(bytes: &[u8], start: usize, pred: fn(u8) -> bool) -> usize {
    let mut j = start;
    while j < bytes.len() && pred(bytes[j]) {
        j += 1;
    }
    j
}

fn is_b64url(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'+' | b'/' | b'=')
}

fn match_pem_block(input: &str, start: usize) -> Option<usize> {
    let rest = &input[start..];
    let after_begin = rest.strip_prefix("-----BEGIN ")?;
    let header_end = after_begin.find("-----")?;
    let label = &after_begin[..header_end];
    if !label.contains("PRIVATE KEY") {
        return None;
    }
    let end_marker = format!("-----END {label}-----");
    if let Some(pos) = rest.find(&end_marker) {
        Some(start + pos + end_marker.len())
    } else {
        let eol = rest.find('\n').unwrap_or(rest.len());
        Some(start + eol)
    }
}

fn match_jwt(bytes: &[u8], start: usize) -> Option<usize> {
    if !is_boundary_before(bytes, start) || !bytes[start..].starts_with(b"eyJ") {
        return None;
    }
    let p1_end = scan_run(bytes, start, is_b64url);
    if p1_end - start < 8 || p1_end >= bytes.len() || bytes[p1_end] != b'.' {
        return None;
    }
    let p2_start = p1_end + 1;
    if !bytes[p2_start..].starts_with(b"eyJ") {
        return None;
    }
    let p2_end = scan_run(bytes, p2_start, is_b64url);
    if p2_end - p2_start < 8 || p2_end >= bytes.len() || bytes[p2_end] != b'.' {
        return None;
    }
    let p3_start = p2_end + 1;
    let p3_end = scan_run(bytes, p3_start, is_b64url);
    if p3_end - p3_start < 8 {
        return None;
    }
    Some(p3_end)
}

fn match_specific_token(bytes: &[u8], i: usize) -> Option<(usize, &'static str)> {
    let len = bytes.len();
    if bytes[i..].starts_with(b"github_") && bytes[i + 7..].starts_with(b"pat_") {
        let end = scan_run(bytes, i + 11, is_token_char);
        if end - (i + 11) >= 20 {
            return Some((end, "[REDACTED:GITHUB_TOKEN]"));
        }
    }
    if len >= i + 4
        && bytes[i] == b'g'
        && bytes[i + 1] == b'h'
        && matches!(bytes[i + 2], b'p' | b'o' | b'u' | b's' | b'r')
        && bytes[i + 3] == b'_'
    {
        let end = scan_run(bytes, i + 4, is_token_char);
        if end - (i + 4) >= 20 {
            return Some((end, "[REDACTED:GITHUB_TOKEN]"));
        }
    }
    for prefix in [b"sk_live_", b"sk_test_", b"rk_live_", b"rk_test_"] {
        if bytes[i..].starts_with(prefix) {
            let end = scan_run(bytes, i + 8, |b| b.is_ascii_alphanumeric());
            if end - (i + 8) >= 16 {
                return Some((end, "[REDACTED:STRIPE_KEY]"));
            }
        }
    }
    if len >= i + 3 && bytes[i] == b's' && bytes[i + 1] == b'k' && bytes[i + 2] == b'-' {
        if bytes[i + 3..].starts_with(b"ant-") {
            let end = scan_run(bytes, i + 7, is_token_char);
            if end - (i + 7) >= 16 {
                return Some((end, "[REDACTED:API_KEY]"));
            }
        }
        if bytes[i + 3..].starts_with(b"proj-") {
            let end = scan_run(bytes, i + 8, is_token_char);
            if end - (i + 8) >= 16 {
                return Some((end, "[REDACTED:API_KEY]"));
            }
        }
        let end = scan_run(bytes, i + 3, is_token_char);
        if end - (i + 3) >= 20 {
            return Some((end, "[REDACTED:API_KEY]"));
        }
    }
    if bytes[i..].starts_with(b"AKIA") || bytes[i..].starts_with(b"ASIA") {
        let end = scan_run(bytes, i + 4, |b| b.is_ascii_uppercase() || b.is_ascii_digit());
        if end - (i + 4) == 16 && (end == len || !bytes[end].is_ascii_alphanumeric()) {
            return Some((end, "[REDACTED:AWS_KEY]"));
        }
    }
    if len >= i + 5
        && &bytes[i..i + 3] == b"xox"
        && matches!(bytes[i + 3], b'b' | b'a' | b'p' | b'r' | b's')
        && bytes[i + 4] == b'-'
    {
        let end = scan_run(bytes, i + 5, is_token_char);
        if end - (i + 5) >= 12 {
            return Some((end, "[REDACTED:SLACK_TOKEN]"));
        }
    }
    if bytes[i..].starts_with(b"AIza") {
        let end = scan_run(bytes, i + 4, is_token_char);
        if end - (i + 4) >= 30 {
            return Some((end, "[REDACTED:GOOGLE_KEY]"));
        }
    }
    if let Some(end) = match_jwt(bytes, i) {
        return Some((end, "[REDACTED:JWT]"));
    }
    None
}

fn match_url_credentials(bytes: &[u8], start: usize) -> Option<(usize, usize)> {
    if !bytes[start..].starts_with(b"://") {
        return None;
    }
    let cred_start = start + 3;
    let mut j = cred_start;
    let mut colon_pos = None;
    while j < bytes.len() && is_url_cred_char(bytes[j]) {
        if bytes[j] == b':' && colon_pos.is_none() {
            colon_pos = Some(j);
        }
        j += 1;
    }
    if j < bytes.len() && bytes[j] == b'@' {
        if let Some(cp) = colon_pos {
            if cp > cred_start && j > cp + 1 {
                return Some((cred_start, j));
            }
        }
    }
    None
}

fn match_auth_header(bytes: &[u8], start: usize) -> Option<(usize, usize, &'static str)> {
    if !is_boundary_before(bytes, start) {
        return None;
    }
    let scheme_len = if bytes.len() >= start + 7
        && bytes[start..start + 6].eq_ignore_ascii_case(b"bearer")
        && bytes[start + 6].is_ascii_whitespace()
    {
        6
    } else if bytes.len() >= start + 6
        && bytes[start..start + 5].eq_ignore_ascii_case(b"basic")
        && bytes[start + 5].is_ascii_whitespace()
    {
        5
    } else {
        return None;
    };
    let mut val_start = start + scheme_len;
    while val_start < bytes.len() && matches!(bytes[val_start], b' ' | b'\t') {
        val_start += 1;
    }
    let val_end = scan_run(bytes, val_start, |b| {
        b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-' | b'+' | b'/' | b'=')
    });
    if val_end - val_start >= 8 {
        if bytes[val_start..val_end].starts_with(b"[REDACTED") {
            return None;
        }
        if let Some((spec_end, tag)) = match_specific_token(bytes, val_start) {
            if spec_end == val_end {
                return Some((val_start, val_end, tag));
            }
        }
        Some((val_start, val_end, "[REDACTED:TOKEN]"))
    } else {
        None
    }
}

fn is_secret_key_name(key_lower: &str) -> bool {
    matches!(
        key_lower,
        "api_key"
            | "apikey"
            | "api-key"
            | "x-api-key"
            | "secret"
            | "secret_key"
            | "secret-key"
            | "client_secret"
            | "client-secret"
            | "access_token"
            | "access-token"
            | "auth_token"
            | "auth-token"
            | "refresh_token"
            | "github_token"
            | "openai_api_key"
            | "anthropic_api_key"
            | "aws_secret_access_key"
            | "password"
            | "passwd"
            | "pwd"
            | "token"
            | "private_key"
    )
}

fn match_key_value_secret(bytes: &[u8], start: usize) -> Option<(usize, usize, &'static str)> {
    if !is_boundary_before(bytes, start) {
        return None;
    }
    let mut key_start = start;
    let mut dashes = 0usize;
    while key_start < bytes.len() && bytes[key_start] == b'-' && dashes < 2 {
        key_start += 1;
        dashes += 1;
    }
    let key_end = scan_run(bytes, key_start, |b| {
        b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
    });
    if key_end == key_start || key_end - key_start > 32 {
        return None;
    }
    let key_str = std::str::from_utf8(&bytes[key_start..key_end]).ok()?;
    let key_lower = key_str.to_ascii_lowercase();
    if !is_secret_key_name(&key_lower) {
        return None;
    }

    let mut j = key_end;
    if j < bytes.len() && matches!(bytes[j], b'"' | b'\'') {
        j += 1;
    }
    while j < bytes.len() && matches!(bytes[j], b' ' | b'\t') {
        j += 1;
    }
    let has_sep = if j < bytes.len() && matches!(bytes[j], b'=' | b':') {
        j += 1;
        while j < bytes.len() && matches!(bytes[j], b' ' | b'\t') {
            j += 1;
        }
        true
    } else {
        dashes > 0 && j > key_end
    };
    if !has_sep || j >= bytes.len() {
        return None;
    }

    let (val_start, val_end) = if matches!(bytes[j], b'"' | b'\'') {
        let q = bytes[j];
        let v0 = j + 1;
        let mut v1 = v0;
        while v1 < bytes.len() && bytes[v1] != q && bytes[v1] != b'\n' {
            v1 += 1;
        }
        (v0, v1)
    } else {
        let v0 = j;
        let v1 = scan_run(bytes, v0, |b| {
            !b.is_ascii_whitespace()
                && !matches!(b, b';' | b',' | b')' | b'}' | b']' | b'"' | b'\'')
        });
        (v0, v1)
    };

    if val_end <= val_start || val_end - val_start < 4 {
        return None;
    }
    let val_slice = &bytes[val_start..val_end];
    if val_slice.starts_with(b"$") || val_slice.starts_with(b"[REDACTED") {
        return None;
    }
    if let Some((spec_end, tag)) = match_specific_token(bytes, val_start) {
        if spec_end == val_end {
            return Some((val_start, val_end, tag));
        }
    }
    Some((val_start, val_end, "[REDACTED:SECRET]"))
}

pub fn redact_secrets(input: &str) -> String {
    if input.is_empty() {
        return String::new();
    }
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(len);
    let mut i = 0usize;

    while i < len {
        if bytes[i] == b'-' {
            if let Some(end) = match_pem_block(input, i) {
                out.push_str("[REDACTED:PRIVATE_KEY]");
                i = end;
                continue;
            }
        }

        if bytes[i] == b':' {
            if let Some((cred_start, cred_end)) = match_url_credentials(bytes, i) {
                out.push_str(&input[i..cred_start]);
                out.push_str("[REDACTED:CREDENTIALS]");
                i = cred_end;
                continue;
            }
        }

        if is_boundary_before(bytes, i) {
            if let Some((end, tag)) = match_specific_token(bytes, i) {
                out.push_str(tag);
                i = end;
                continue;
            }
            if let Some((val_start, val_end, tag)) = match_auth_header(bytes, i) {
                out.push_str(&input[i..val_start]);
                out.push_str(tag);
                i = val_end;
                continue;
            }
        }

        if bytes[i] == b'-' || bytes[i].is_ascii_alphabetic() {
            if let Some((val_start, val_end, tag)) = match_key_value_secret(bytes, i) {
                out.push_str(&input[i..val_start]);
                out.push_str(tag);
                i = val_end;
                continue;
            }
        }

        let ch = input[i..].chars().next().unwrap();
        out.push(ch);
        i += ch.len_utf8();
    }

    out
}

pub fn redact_batch(batch_nul_separated: &str) -> String {
    if batch_nul_separated.is_empty() {
        return String::new();
    }
    let mut out = String::with_capacity(batch_nul_separated.len());
    for (idx, item) in batch_nul_separated.split('\0').enumerate() {
        if idx > 0 {
            out.push('\0');
        }
        out.push_str(&redact_secrets(item));
    }
    out
}
