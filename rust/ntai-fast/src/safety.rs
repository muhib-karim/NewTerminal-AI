#![forbid(unsafe_code)]

use std::collections::HashSet;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TokenKind {
    Param,
    Const,
    Null,
    Block,
    Dyn,
}

#[derive(Debug, Clone)]
pub struct GateToken {
    pub kind: TokenKind,
    pub text: String,
    pub flag: Option<String>,
    pub arg: Option<String>,
}

impl GateToken {
    pub fn from_text(text: &str) -> Self {
        let flag = extract_flag(text);
        Self {
            kind: TokenKind::Const,
            text: text.to_string(),
            flag,
            arg: None,
        }
    }
}

pub fn has_disallowed_control_or_format(s: &str) -> bool {
    for ch in s.chars() {
        if matches!(ch, '\t' | '\r' | '\n') {
            continue;
        }
        let cp = ch as u32;
        // Unicode Cc (Control)
        if cp <= 0x1F || (0x7F..=0x9F).contains(&cp) {
            return true;
        }
        // Unicode Cf (Format: soft hyphen, bidi overrides, zero-width chars, BOM, etc.)
        if matches!(
            cp,
            0x00AD
                | 0x0600..=0x0605
                | 0x061C
                | 0x06DD
                | 0x070F
                | 0x0890..=0x0891
                | 0x08E2
                | 0x180E
                | 0x200B..=0x200F
                | 0x202A..=0x202E
                | 0x2060..=0x2064
                | 0x2066..=0x206F
                | 0xFEFF
                | 0xFFF9..=0xFFFB
                | 0x110BD
                | 0x110CD
                | 0x13430..=0x1343F
                | 0x1BCA0..=0x1BCA3
                | 0x1D173..=0x1D17A
                | 0xE0001
                | 0xE0020..=0xE007F
        ) {
            return true;
        }
    }
    false
}

fn is_unicode_dash(c: char) -> bool {
    matches!(c, '-' | '\u{2013}' | '\u{2014}' | '\u{2015}')
}

fn extract_flag(text: &str) -> Option<String> {
    let mut chars = text.chars().peekable();
    let mut dashes = 0usize;
    while let Some(&c) = chars.peek() {
        if is_unicode_dash(c) && dashes < 2 {
            dashes += 1;
            chars.next();
        } else {
            break;
        }
    }
    if dashes == 0 {
        return None;
    }
    let rest: String = chars.collect();
    if rest.is_empty() || rest.chars().next().is_some_and(is_unicode_dash) {
        return None;
    }
    Some(rest.to_ascii_lowercase())
}

pub fn decode_encoded_tokens(encoded: &str) -> Vec<GateToken> {
    if encoded.is_empty() {
        return Vec::new();
    }
    let mut out = Vec::new();
    for rec in encoded.split('\x1e') {
        if rec.is_empty() {
            continue;
        }
        let mut parts = rec.splitn(4, '\x1f');
        let kind_str = parts.next().unwrap_or("");
        let text = parts.next().unwrap_or("").to_string();
        let flag_s = parts.next().unwrap_or("");
        let arg_s = parts.next().unwrap_or("");
        let kind = match kind_str {
            "param" => TokenKind::Param,
            "const" => TokenKind::Const,
            "null" => TokenKind::Null,
            "block" => TokenKind::Block,
            _ => TokenKind::Dyn,
        };
        let flag = if flag_s.is_empty() {
            None
        } else {
            Some(flag_s.to_ascii_lowercase())
        };
        let arg = if arg_s.is_empty() {
            None
        } else {
            Some(arg_s.to_string())
        };
        out.push(GateToken {
            kind,
            text,
            flag,
            arg,
        });
    }
    out
}

fn resolve_alias(name: &str) -> &str {
    match name {
        "ri" | "rm" | "rmdir" | "rd" | "del" | "erase" => "remove-item",
        "rp" => "remove-itemproperty",
        "clc" => "clear-content",
        "cli" => "clear-item",
        "clp" => "clear-itemproperty",
        "iex" => "invoke-expression",
        "icm" => "invoke-command",
        "saps" | "start" => "start-process",
        "sc" => "set-content",
        "mi" | "mv" | "move" => "move-item",
        "ci" | "cp" | "copy" | "cpi" => "copy-item",
        "ni" => "new-item",
        "si" => "set-item",
        "sp" => "set-itemproperty",
        "rni" | "ren" => "rename-item",
        "%" | "foreach" => "foreach-object",
        "tee" => "tee-object",
        "kill" | "spps" => "stop-process",
        "spsv" => "stop-service",
        "epcsv" => "export-csv",
        "sal" => "set-alias",
        "nal" => "new-alias",
        "ipal" => "import-alias",
        "iwr" => "invoke-webrequest",
        "irm" => "invoke-restmethod",
        "r" | "ihy" => "invoke-history",
        "ii" => "invoke-item",
        _ => name,
    }
}

fn destructive_verb_reason(verb: &str) -> Option<&'static str> {
    match verb {
        "remove" => Some("deletes something"),
        "clear" => Some("erases content"),
        "format" => Some("formats a volume"),
        "uninstall" => Some("uninstalls software"),
        "reset" => Some("resets state"),
        "stop" => Some("stops a process, a service or the computer"),
        "restart" => Some("restarts a service or the computer"),
        _ => None,
    }
}

fn is_verb_exempt(cmdlet: &str) -> bool {
    matches!(
        cmdlet,
        "clear-host"
            | "clear-variable"
            | "clear-history"
            | "remove-variable"
            | "remove-module"
            | "remove-job"
            | "remove-event"
            | "remove-typedata"
            | "remove-psbreakpoint"
            | "remove-pssession"
            | "format-table"
            | "format-list"
            | "format-wide"
            | "format-custom"
            | "format-hex"
            | "stop-job"
            | "stop-transcript"
    )
}

fn flagged_cmdlet_reason(cmdlet: &str) -> Option<&'static str> {
    match cmdlet {
        "invoke-expression" => Some("executes a string as code"),
        "invoke-command" => Some("executes a script block or file locally or remotely"),
        "add-type" => Some("compiles and loads code"),
        "invoke-history" => Some("re-runs an earlier command"),
        "invoke-item" => {
            Some("opens a file with its default handler, which runs executables and scripts")
        }
        "set-alias" | "new-alias" => Some("redefines a command name"),
        "import-alias" => Some("redefines command names"),
        "invoke-cimmethod" | "invoke-wmimethod" => Some("calls a CIM/WMI method"),
        "set-content" | "out-file" | "export-csv" | "export-clixml" | "start-transcript" => {
            Some("overwrites a file")
        }
        "set-item" => Some("overwrites a file, variable or provider item"),
        "set-executionpolicy" => Some("changes the PowerShell script execution policy"),
        "start-bitstransfer" => Some("downloads or uploads files and can overwrite existing files"),
        "set-acl" => Some("modifies file or registry access permissions"),
        "set-mppreference" => Some("changes Windows Defender security settings"),
        "add-mppreference" => Some("changes Windows Defender security exclusions"),
        "enable-psremoting" => Some("enables remote PowerShell execution"),
        "disable-bitlocker" => Some("disables disk encryption"),
        "disable-localuser" => Some("disables a local user account"),
        "disable-scheduledtask" => Some("disables a scheduled task"),
        "disable-windowsoptionalfeature" => Some("disables a Windows system feature"),
        "register-objectevent"
        | "register-cimindicationevent"
        | "register-wmievent" => Some("registers an event handler that runs code asynchronously"),
        "initialize-disk" => Some("re-initialises a disk"),
        "initialize-volume" => Some("re-initialises a volume"),
        "set-partition" | "resize-partition" => Some("changes a partition"),
        "set-disk" => Some("changes a disk"),
        "restore-computer" => Some("rolls the system back to a restore point"),
        "unregister-scheduledtask" => Some("deletes a scheduled task"),
        "register-scheduledtask" | "register-scheduledjob" => {
            Some("schedules a command to run later, where the gate cannot check it")
        }
        "new-service" => Some("installs a service that runs a command the gate cannot check"),
        _ => None,
    }
}

fn is_known_verb(verb: &str) -> bool {
    matches!(
        verb,
        "add"
            | "approve"
            | "assert"
            | "backup"
            | "block"
            | "build"
            | "checkpoint"
            | "clear"
            | "close"
            | "compare"
            | "complete"
            | "compress"
            | "confirm"
            | "connect"
            | "convert"
            | "convertfrom"
            | "convertto"
            | "copy"
            | "debug"
            | "deny"
            | "deploy"
            | "disable"
            | "disconnect"
            | "dismount"
            | "edit"
            | "enable"
            | "enter"
            | "exit"
            | "expand"
            | "export"
            | "find"
            | "format"
            | "get"
            | "grant"
            | "group"
            | "hide"
            | "import"
            | "initialize"
            | "install"
            | "invoke"
            | "join"
            | "limit"
            | "lock"
            | "measure"
            | "merge"
            | "mount"
            | "move"
            | "new"
            | "open"
            | "optimize"
            | "out"
            | "ping"
            | "pop"
            | "protect"
            | "publish"
            | "push"
            | "read"
            | "receive"
            | "redo"
            | "register"
            | "remove"
            | "rename"
            | "repair"
            | "request"
            | "reset"
            | "resize"
            | "resolve"
            | "restart"
            | "restore"
            | "resume"
            | "revoke"
            | "save"
            | "search"
            | "select"
            | "send"
            | "set"
            | "show"
            | "skip"
            | "split"
            | "start"
            | "step"
            | "stop"
            | "submit"
            | "suspend"
            | "switch"
            | "sync"
            | "test"
            | "trace"
            | "unblock"
            | "undo"
            | "uninstall"
            | "unlock"
            | "unprotect"
            | "unpublish"
            | "unregister"
            | "update"
            | "use"
            | "wait"
            | "watch"
            | "write"
            | "foreach"
            | "where"
            | "sort"
            | "tee"
    )
}

fn is_readonly_verb(verb: &str) -> bool {
    matches!(
        verb,
        "get"
            | "test"
            | "select"
            | "where"
            | "sort"
            | "group"
            | "format"
            | "measure"
            | "find"
            | "show"
            | "resolve"
            | "import"
            | "write"
            | "read"
            | "convertto"
            | "convertfrom"
            | "join"
            | "split"
            | "compare"
            | "foreach"
            | "search"
    )
}

fn is_shell(name: &str) -> bool {
    matches!(
        name,
        "powershell"
            | "pwsh"
            | "cmd"
            | "bash"
            | "sh"
            | "zsh"
            | "dash"
            | "ksh"
            | "csh"
            | "tcsh"
            | "fish"
            | "wsl"
            | "ssh"
    )
}

fn native_always_reason(name: &str) -> Option<&'static str> {
    if is_shell(name) {
        return Some("starts a nested shell the gate cannot inspect");
    }
    match name {
        "sudo" | "doas" | "su" | "runas" | "gsudo" | "pkexec" => {
            Some("runs a command with elevated rights")
        }
        "mshta" | "wscript" | "cscript" | "rundll32" | "regsvr32" | "wmic" | "forfiles"
        | "schtasks" | "at" | "crontab" => Some("launches code the gate cannot inspect"),
        "unlink" | "shred" | "srm" | "sdelete" | "wipe" | "truncate" => {
            Some("deletes or truncates files")
        }
        "format" | "diskpart" | "fdisk" | "sfdisk" | "gdisk" | "parted" | "wipefs" | "dd"
        | "mkswap" | "cipher" | "fsutil" | "bcdedit" | "vssadmin" | "wbadmin" => {
            Some("modifies disks or volumes")
        }
        "shutdown" | "reboot" | "poweroff" | "halt" | "logoff" | "init" | "telinit" => {
            Some("shuts down or restarts the system")
        }
        "pkill" | "killall" | "taskkill" | "tskill" => Some("kills processes"),
        "regedit" => Some("modifies the registry"),
        _ => None,
    }
}

fn interpreter_letters(name: &str) -> Option<(&'static str, &'static str)> {
    // Handle exact names and version-suffixed names like python3.12, ruby3.2, php8.3, perl5.38, lua5.4, node20
    let base = match name {
        "python" | "python2" | "python3" | "py" => return Some(("python", "c")),
        "perl" => return Some(("perl", "eE")),
        "ruby" => return Some(("ruby", "e")),
        "node" | "nodejs" => return Some(("node", "ep")),
        "bun" => return Some(("bun", "ep")),
        "deno" => return Some(("deno", "")),
        "php" => return Some(("php", "r")),
        "lua" => return Some(("lua", "e")),
        "osascript" => return Some(("osascript", "e")),
        _ => name,
    };
    let prefixes: &[(&str, &str)] = &[
        ("python", "c"),
        ("perl", "eE"),
        ("ruby", "e"),
        ("node", "ep"),
        ("php", "r"),
        ("lua", "e"),
    ];
    for &(prefix, letters) in prefixes {
        if let Some(suffix) = base.strip_prefix(prefix) {
            if !suffix.is_empty() && suffix.bytes().all(|b| b.is_ascii_digit() || b == b'.') {
                return Some((prefix, letters));
            }
        }
    }
    None
}

fn is_wrapper(name: &str) -> bool {
    matches!(
        name,
        "env"
            | "nohup"
            | "nice"
            | "ionice"
            | "time"
            | "command"
            | "exec"
            | "xargs"
            | "stdbuf"
            | "timeout"
            | "watch"
            | "busybox"
            | "setsid"
    )
}

fn safe_subcommands(name: &str) -> Option<&'static [&'static str]> {
    match name {
        "reg" => Some(&["query", "compare"]),
        "systemctl" => Some(&[
            "status",
            "list-units",
            "list-unit-files",
            "list-timers",
            "list-sockets",
            "list-jobs",
            "list-dependencies",
            "is-active",
            "is-enabled",
            "is-failed",
            "show",
            "cat",
            "get-default",
            "help",
        ]),
        "diskutil" => Some(&["list", "info"]),
        "launchctl" => Some(&["list", "print"]),
        _ => None,
    }
}

fn is_readonly_native(name: &str) -> bool {
    matches!(
        name,
        "grep"
            | "egrep"
            | "fgrep"
            | "rg"
            | "ag"
            | "ack"
            | "findstr"
            | "cat"
            | "type"
            | "more"
            | "less"
            | "head"
            | "tail"
            | "wc"
            | "sort"
            | "uniq"
            | "cut"
            | "tr"
            | "echo"
            | "printf"
            | "man"
            | "which"
            | "where"
            | "whereis"
            | "whoami"
            | "hostname"
            | "date"
            | "ls"
            | "dir"
            | "tree"
            | "ps"
            | "top"
            | "df"
            | "du"
            | "free"
            | "uname"
            | "ping"
            | "tracert"
            | "traceroute"
            | "nslookup"
            | "dig"
            | "ipconfig"
            | "ifconfig"
            | "netstat"
            | "lsblk"
            | "id"
    )
}

fn is_null_device(s: &str) -> bool {
    let lower = s.to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "nul" | "nul:" | "/dev/null" | "\\\\.\\nul" | "$null"
    )
}

fn is_registry_path(lower: &str) -> bool {
    lower.starts_with("registry::")
        || lower.starts_with("hklm:")
        || lower.starts_with("hkcu:")
        || lower.starts_with("hkcr:")
        || lower.starts_with("hku:")
        || lower.starts_with("hkcc:")
        || lower.starts_with("hkey_")
}

fn is_alias_or_function_path(lower: &str) -> bool {
    lower.starts_with("alias:") || lower.starts_with("function:")
}

pub fn is_member_denied(member: &str) -> bool {
    let lower = member.to_ascii_lowercase();
    let exact = matches!(
        lower.as_str(),
        "kill"
            | "reboot"
            | "shutdown"
            | "closemainwindow"
            | "format"
            | "truncate"
            | "moveto"
            | "copyto"
            | "start"
            | "run"
            | "dynamicinvoke"
            | "newscriptblock"
            | "expandstring"
            | "getmethod"
            | "getmethods"
            | "getmember"
            | "getmembers"
            | "getconstructor"
            | "getconstructors"
            | "encrypt"
            | "setlength"
            | "setaccesscontrol"
            | "setvalue"
    );
    if exact {
        return true;
    }
    const PREFIXES: &[&str] = &[
        "delete",
        "remove",
        "clear",
        "terminate",
        "stop",
        "restart",
        "win32shutdown",
        "uninstall",
        "erase",
        "purge",
        "wipe",
        "drop",
        "destroy",
        "create",
        "open",
        "save",
        "exec",
        "shellexecute",
        "invoke",
        "load",
        "download",
    ];
    for &p in PREFIXES {
        if let Some(rest) = lower.strip_prefix(p) {
            if rest.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') {
                return true;
            }
        }
    }
    false
}

pub fn is_safe_static_call(full_type_name: &str, member: &str) -> bool {
    let lower = full_type_name.to_ascii_lowercase();
    let no_sys = lower.strip_prefix("system.").unwrap_or(&lower);
    let key = no_sys.split('[').next().unwrap_or(no_sys);
    let is_all = matches!(
        key,
        "math"
            | "string"
            | "char"
            | "int"
            | "int16"
            | "int32"
            | "int64"
            | "long"
            | "uint32"
            | "uint64"
            | "double"
            | "single"
            | "float"
            | "decimal"
            | "bool"
            | "boolean"
            | "byte"
            | "bigint"
            | "numerics.biginteger"
            | "datetime"
            | "datetimeoffset"
            | "timespan"
            | "timezoneinfo"
            | "guid"
            | "version"
            | "semver"
            | "convert"
            | "bitconverter"
            | "array"
            | "enum"
            | "uri"
            | "regex"
            | "text.regularexpressions.regex"
            | "text.encoding"
            | "text.stringbuilder"
            | "io.path"
            | "console"
            | "ipaddress"
            | "net.ipaddress"
            | "net.dns"
            | "net.webutility"
            | "web.httputility"
            | "cultureinfo"
            | "globalization.cultureinfo"
            | "runtime.interopservices.runtimeinformation"
            | "pscustomobject"
            | "psobject"
            | "hashtable"
            | "ordered"
            | "object"
            | "random"
            | "collections.arraylist"
            | "collections.generic.list"
            | "collections.generic.dictionary"
            | "collections.generic.hashset"
            | "linq.enumerable"
            | "diagnostics.stopwatch"
            | "net.networkinformation.networkinterface"
            | "net.networkinformation.ipglobalproperties"
    );
    if is_all {
        return true;
    }
    let m = member.to_ascii_lowercase();
    if m == "new" {
        return false;
    }
    match key {
        "environment" => {
            matches!(
                m.as_str(),
                "newline"
                    | "machinename"
                    | "username"
                    | "userdomainname"
                    | "osversion"
                    | "processorcount"
                    | "getenvironmentvariable"
                    | "getenvironmentvariables"
                    | "expandenvironmentvariables"
                    | "getfolderpath"
                    | "currentdirectory"
                    | "tickcount"
                    | "tickcount64"
                    | "version"
                    | "systemdirectory"
                    | "getlogicaldrives"
                    | "processid"
                    | "processpath"
                    | "commandline"
                    | "getcommandlineargs"
                    | "userinteractive"
                    | "workingset"
                    | "systempagesize"
            ) || (m.starts_with("is64bit")
                && m.len() > 7
                && m[7..]
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'_'))
        }
        "io.file" => matches!(
            m.as_str(),
            "exists"
                | "readalltext"
                | "readalllines"
                | "readallbytes"
                | "readlines"
                | "getattributes"
                | "getlastwritetime"
                | "getlastwritetimeutc"
                | "getlastaccesstime"
                | "getlastaccesstimeutc"
                | "getcreationtime"
                | "getcreationtimeutc"
        ),
        "io.directory" => {
            matches!(
                m.as_str(),
                "exists"
                    | "getfiles"
                    | "getdirectories"
                    | "getfilesystementries"
                    | "getcurrentdirectory"
                    | "getparent"
                    | "getlogicaldrives"
                    | "getdirectoryroot"
                    | "getlastwritetime"
                    | "getlastwritetimeutc"
                    | "getlastaccesstime"
                    | "getlastaccesstimeutc"
                    | "getcreationtime"
                    | "getcreationtimeutc"
            ) || (m.starts_with("enumerate")
                && m.len() > 9
                && m[9..]
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'_'))
        }
        "io.driveinfo" => m == "getdrives",
        "security.principal.windowsidentity" => m == "getcurrent",
        _ => false,
    }
}

fn is_destructive_word(raw_lower: &str) -> bool {
    let stripped = raw_lower
        .strip_prefix("--")
        .or_else(|| raw_lower.strip_prefix('-'))
        .or_else(|| raw_lower.strip_prefix('/'))
        .unwrap_or(raw_lower);
    let core = stripped.split('=').next().unwrap_or(stripped);
    if matches!(
        core,
        "delete"
            | "del"
            | "destroy"
            | "purge"
            | "prune"
            | "remove"
            | "rm"
            | "rmi"
            | "rb"
            | "rmdir"
            | "rd"
            | "unlink"
            | "shred"
            | "srm"
            | "sdelete"
            | "uninstall"
            | "drop"
            | "wipe"
            | "wipefs"
            | "format"
            | "diskpart"
            | "fdisk"
            | "parted"
            | "dd"
            | "mkswap"
            | "kill"
            | "pkill"
            | "killall"
            | "taskkill"
            | "truncate"
            | "reset"
            | "force"
            | "hard"
            | "mirror"
            | "overwrite"
            | "nuke"
            | "stop"
            | "restart"
            | "shutdown"
            | "reboot"
            | "poweroff"
            | "halt"
    ) {
        return true;
    }
    if let Some(rest) = core.strip_prefix("erase") {
        if rest.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') {
            return true;
        }
    }
    core.starts_with("mkfs") && !core.chars().any(char::is_whitespace)
}

fn test_gate_flag(tokens: &[GateToken], full: &str, min: usize) -> bool {
    for t in tokens {
        if let Some(ref f) = t.flag {
            let name = f.split([':', '=']).next().unwrap_or(f);
            if name.len() >= min && full.starts_with(name) {
                return true;
            }
        }
    }
    false
}

fn get_gate_flag_value(tokens: &[GateToken], full: &str, min: usize) -> Option<String> {
    for (i, t) in tokens.iter().enumerate() {
        if t.kind != TokenKind::Param {
            continue;
        }
        let Some(ref f) = t.flag else { continue };
        if f.len() < min || !full.starts_with(f.as_str()) {
            continue;
        }
        if let Some(ref a) = t.arg {
            return Some(a.trim_matches(|c| c == '"' || c == '\'').to_string());
        }
        if i + 1 < tokens.len() {
            return Some(tokens[i + 1].text.clone());
        }
    }
    None
}

fn test_git_long_option(words: &[&str], names: &[&str]) -> bool {
    for &w in words {
        if let Some(rest) = w.strip_prefix("--") {
            if rest.is_empty() {
                continue;
            }
            let opt = rest.split('=').next().unwrap_or(rest).to_ascii_lowercase();
            if opt.len() < 2 {
                continue;
            }
            for &cand in names {
                if cand.starts_with(opt.as_str()) {
                    return true;
                }
            }
        }
    }
    false
}

fn is_dangerous_git_config_key(lower: &str) -> bool {
    if lower.starts_with("alias.") {
        return true;
    }
    if matches!(
        lower,
        "core.sshcommand"
            | "core.pager"
            | "core.editor"
            | "core.fsmonitor"
            | "core.hookspath"
            | "core.gitproxy"
            | "core.askpass"
            | "diff.external"
            | "credential.helper"
            | "sequence.editor"
    ) {
        return true;
    }
    if lower.starts_with("filter.") && (lower.ends_with(".clean") || lower.ends_with(".smudge")) {
        return true;
    }
    if (lower.starts_with("difftool.") || lower.starts_with("mergetool."))
        && lower.ends_with(".cmd")
    {
        return true;
    }
    false
}

fn classify_git(words: &[&str], has_dynamic: bool) -> Option<String> {
    if has_dynamic {
        return Some("git is called with arguments that are only known at run time".to_string());
    }
    let mut i = 0usize;
    while i < words.len() {
        let cur = words[i];
        if cur == "-c"
            || cur == "--config-env"
            || cur == "--exec-path"
            || cur.starts_with("--exec-path=")
            || cur.starts_with("--config-env=")
            || (cur.starts_with("-c") && cur.len() > 2)
        {
            return Some("git -c / --exec-path can redefine what git runs".to_string());
        }
        if matches!(cur, "-C" | "--git-dir" | "--work-tree" | "--namespace") {
            i += 2;
            continue;
        }
        if cur.starts_with('-') {
            i += 1;
            continue;
        }
        break;
    }
    if i >= words.len() {
        return None;
    }
    let sub = words[i].to_ascii_lowercase();
    let rest = &words[i + 1..];
    let rest_lower: Vec<String> = rest.iter().map(|s| s.to_ascii_lowercase()).collect();
    let mut short = String::new();
    for &w in rest {
        if w.len() >= 2 && w.starts_with('-') && w[1..].bytes().all(|b| b.is_ascii_alphabetic()) {
            short.push_str(&w[1..]);
        }
    }
    let positional: Vec<&str> = rest
        .iter()
        .copied()
        .filter(|w| !w.starts_with('-'))
        .collect();

    match sub.as_str() {
        "reset" => {
            if test_git_long_option(rest, &["hard", "merge", "keep"]) {
                return Some("git reset --hard discards local work".to_string());
            }
        }
        "clean" => {
            if !short.contains('n') && !test_git_long_option(rest, &["dry-run"]) {
                return Some("git clean deletes untracked files".to_string());
            }
        }
        "checkout" => {
            if rest.contains(&"--")
                || rest.contains(&".")
                || short.contains('f')
                || test_git_long_option(rest, &["force"])
            {
                return Some("git checkout discards local changes".to_string());
            }
            let creates_branch = short.contains('b')
                || short.contains('B')
                || short.contains('t')
                || test_git_long_option(rest, &["orphan", "track"]);
            if positional.len() >= 2 && !creates_branch {
                return Some("git checkout overwrites files with another version".to_string());
            }
        }
        "switch" => {
            if short.contains('f')
                || short.contains('C')
                || test_git_long_option(rest, &["force", "discard-changes", "force-create"])
            {
                return Some("git switch discards local changes".to_string());
            }
        }
        "restore" => {
            let staged = short.contains('S') || test_git_long_option(rest, &["staged"]);
            let worktree = short.contains('W') || test_git_long_option(rest, &["worktree"]);
            if !staged || worktree {
                return Some("git restore discards local changes".to_string());
            }
        }
        "push" => {
            if test_git_long_option(rest, &["receive-pack", "exec"]) {
                return Some("git push --receive-pack / --exec runs an arbitrary command".to_string());
            }
            let has_force_refspec = rest
                .iter()
                .any(|w| w.starts_with('+') || (w.starts_with(':') && w.len() > 1));
            if short.contains('f')
                || short.contains('d')
                || test_git_long_option(
                    rest,
                    &[
                        "force",
                        "force-with-lease",
                        "force-if-includes",
                        "delete",
                        "mirror",
                        "prune",
                    ],
                )
                || has_force_refspec
            {
                return Some("git push rewrites or deletes remote refs".to_string());
            }
        }
        "branch" => {
            let delete = short.contains('d') || test_git_long_option(rest, &["delete"]);
            let force = short.contains('f') || test_git_long_option(rest, &["force"]);
            if short.contains('D') || (delete && force) {
                return Some("git branch -D force-deletes a branch".to_string());
            }
        }
        "stash" => {
            if rest_lower.iter().any(|w| w == "drop" || w == "clear") {
                return Some("git stash drop/clear deletes stashed work".to_string());
            }
        }
        "rm" => {
            if !test_git_long_option(rest, &["cached"]) {
                return Some("git rm deletes files".to_string());
            }
        }
        "reflog" => {
            if rest_lower.iter().any(|w| w == "expire" || w == "delete") {
                return Some("git reflog expire/delete removes recovery data".to_string());
            }
        }
        "gc" => {
            if test_git_long_option(rest, &["prune"]) {
                return Some("git gc --prune removes recovery data".to_string());
            }
        }
        "worktree" => {
            if rest_lower.iter().any(|w| w == "remove" || w == "prune") {
                return Some("git worktree remove deletes a working tree".to_string());
            }
        }
        "bisect" => {
            if positional
                .first()
                .is_some_and(|p| p.eq_ignore_ascii_case("run"))
            {
                return Some("git bisect run executes an arbitrary command".to_string());
            }
        }
        "rebase" => {
            if short.contains('x')
                || short.contains('e')
                || test_git_long_option(rest, &["exec", "command"])
            {
                return Some("git rebase --exec runs an arbitrary command".to_string());
            }
        }
        "submodule" => {
            if rest_lower.iter().any(|w| w == "deinit") {
                return Some("git submodule deinit removes submodule work trees".to_string());
            }
            if rest_lower.iter().any(|w| w == "foreach") {
                return Some("git submodule foreach runs an arbitrary command".to_string());
            }
        }
        "difftool" => {
            if short.contains('x')
                || short.contains('e')
                || test_git_long_option(rest, &["extcmd", "command"])
            {
                return Some("git difftool --extcmd runs an arbitrary command".to_string());
            }
        }
        "mergetool" => {
            if short.contains('t') || test_git_long_option(rest, &["tool"]) {
                return Some("git mergetool can invoke an arbitrary command".to_string());
            }
        }
        "clone" | "fetch" | "pull" | "ls-remote" => {
            if test_git_long_option(rest, &["upload-pack"]) {
                return Some("git --upload-pack runs an arbitrary command".to_string());
            }
        }
        "archive" => {
            if test_git_long_option(rest, &["exec"]) {
                return Some("git archive --exec runs an arbitrary command".to_string());
            }
        }
        "update-ref" => {
            if rest.contains(&"-d") {
                return Some("git update-ref -d deletes a ref".to_string());
            }
        }
        "config" => {
            if rest_lower.iter().any(|w| is_dangerous_git_config_key(w)) {
                return Some("git config alias can make git run arbitrary commands".to_string());
            }
        }
        "filter-branch" | "filter-repo" => {
            return Some(format!("git {sub} rewrites history"));
        }
        _ => {}
    }
    None
}

fn bare_name(name: &str) -> String {
    let last = name.rsplit(['\\', '/']).next().unwrap_or(name);
    let lower = last.to_ascii_lowercase();
    for ext in [".exe", ".com", ".bat", ".cmd"] {
        if let Some(stripped) = lower.strip_suffix(ext) {
            return stripped.to_string();
        }
    }
    lower
}

fn is_cmdlet_shape(n: &str) -> Option<&str> {
    let (verb, noun) = n.split_once('-')?;
    if !verb.is_empty()
        && verb.bytes().all(|b| b.is_ascii_lowercase())
        && !noun.is_empty()
        && noun.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
        && is_known_verb(verb)
    {
        Some(verb)
    } else {
        None
    }
}

fn is_duration_or_number(s: &str) -> bool {
    if s.is_empty() {
        return false;
    }
    let bytes = s.as_bytes();
    let end = if matches!(bytes[bytes.len() - 1], b's' | b'm' | b'h' | b'd') {
        bytes.len() - 1
    } else {
        bytes.len()
    };
    if end == 0 {
        return false;
    }
    bytes[..end]
        .iter()
        .all(|&b| b.is_ascii_digit() || b == b'.')
}

fn looks_like_command_word(s: &str) -> bool {
    !s.is_empty()
        && s.chars().all(|c| {
            c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '\\' | '/' | ':' | '~' | '-')
        })
}

fn is_shell_exec_flag(lower: &str) -> bool {
    if matches!(
        lower,
        "-c" | "/c" | "/k" | "-command" | "-e" | "-ec" | "-encodedcommand" | "-f" | "-file"
    ) {
        return true;
    }
    if lower.starts_with("-enc")
        && lower[4..]
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_')
    {
        return true;
    }
    if (lower.starts_with("-c") || lower.starts_with("/c") || lower.starts_with("/k"))
        && lower.len() > 2
        && !lower.starts_with("--")
    {
        return true;
    }
    false
}

pub fn classify_named_command(
    name: &str,
    tokens: &[GateToken],
    piped: bool,
    depth: u32,
) -> Option<String> {
    if depth > 6 {
        return Some("commands are nested too deeply to analyse".to_string());
    }
    let bare = bare_name(name);
    if bare.is_empty() {
        return None;
    }
    let n = resolve_alias(&bare);

    let consts: Vec<&str> = tokens
        .iter()
        .filter(|t| t.kind == TokenKind::Const)
        .map(|t| t.text.as_str())
        .collect();
    let has_dynamic = tokens.iter().any(|t| t.kind == TokenKind::Dyn);
    let has_block = tokens.iter().any(|t| t.kind == TokenKind::Block);
    let words: Vec<&str> = tokens
        .iter()
        .filter(|t| matches!(t.kind, TokenKind::Const | TokenKind::Param))
        .map(|t| t.text.as_str())
        .collect();
    let lower: Vec<String> = words.iter().map(|w| w.to_ascii_lowercase()).collect();

    // ---- PowerShell cmdlets ----
    if let Some(reason) = flagged_cmdlet_reason(n) {
        return Some(format!("{n} {reason}"));
    }

    if let Some(verb) = is_cmdlet_shape(n) {
        if let Some(reason) = destructive_verb_reason(verb) {
            if !is_verb_exempt(n) {
                return Some(format!("{n} {reason}"));
            }
        }
        if test_gate_flag(tokens, "confirm", 4) {
            return Some(format!("{n} overrides its confirmation prompt"));
        }

        match n {
            "new-item" => {
                let item_type = get_gate_flag_value(tokens, "itemtype", 1)
                    .or_else(|| get_gate_flag_value(tokens, "type", 2))
                    .unwrap_or_default()
                    .to_ascii_lowercase();
                if test_gate_flag(tokens, "force", 1)
                    && item_type != "directory"
                    && item_type != "container"
                {
                    return Some("new-item -Force replaces an existing file".to_string());
                }
                if lower.iter().any(|w| is_alias_or_function_path(w)) {
                    return Some("new-item redefines a command name".to_string());
                }
                return None;
            }
            "tee-object" => {
                let to_var = test_gate_flag(tokens, "variable", 1);
                let appends = test_gate_flag(tokens, "append", 1);
                if !to_var && !appends {
                    return Some("tee-object overwrites a file".to_string());
                }
                return None;
            }
            "copy-item" | "move-item" => {
                for t in tokens {
                    if t.kind == TokenKind::Null
                        || (t.kind == TokenKind::Const && is_null_device(&t.text))
                    {
                        return Some(format!("{n} to or from the null device destroys the file"));
                    }
                    if let Some(ref f) = t.flag {
                        let is_force = matches!(f.as_str(), "f" | "fo" | "for" | "forc" | "force");
                        let is_cluster = (2..=4).contains(&f.len())
                            && f.bytes().all(|b| b.is_ascii_lowercase())
                            && f.contains('f')
                            && !f.starts_with("fi")
                            && !f.starts_with("fro");
                        if is_force || is_cluster {
                            return Some(format!("{n} -Force overwrites the destination"));
                        }
                    }
                }
                if lower.iter().any(|w| is_registry_path(w)) {
                    return Some(format!("{n} writes to the registry"));
                }
                if lower.iter().any(|w| is_alias_or_function_path(w)) {
                    return Some(format!("{n} redefines a command name"));
                }
                return None;
            }
            "foreach-object" => {
                for &c in &consts {
                    if is_member_denied(c) {
                        return Some(format!("foreach-object calls the member '{c}' on each object"));
                    }
                }
                if let Some(val) = get_gate_flag_value(tokens, "membername", 1) {
                    if val == "<dynamic>" {
                        return Some(
                            "foreach-object calls a member whose name is only known at run time"
                                .to_string(),
                        );
                    }
                }
                if has_dynamic && !has_block {
                    return Some(
                        "foreach-object calls a member whose name is only known at run time"
                            .to_string(),
                    );
                }
                return None;
            }
            "new-object" => {
                if test_gate_flag(tokens, "comobject", 1) {
                    return Some(
                        "new-object -ComObject creates a COM object the gate cannot inspect"
                            .to_string(),
                    );
                }
                let type_name = get_gate_flag_value(tokens, "typename", 1)
                    .or_else(|| consts.first().map(|s| (*s).to_string()))
                    .unwrap_or_default();
                if !is_safe_static_call(&type_name, "new") {
                    return Some(format!(
                        "new-object creates the unvetted type '{type_name}'"
                    ));
                }
                return None;
            }
            "start-job" | "start-threadjob" => {
                if test_gate_flag(tokens, "filepath", 1) {
                    return Some(format!("{n} executes an external script file"));
                }
                if has_dynamic && !has_block {
                    return Some(format!(
                        "{n} runs a script block that is only known at run time"
                    ));
                }
                return None;
            }
            "start-process" => {
                if has_dynamic {
                    return Some(
                        "start-process is given a target or arguments that are only known at run time"
                            .to_string(),
                    );
                }
                if test_gate_flag(tokens, "verb", 1) {
                    return Some("start-process -Verb can elevate the new process".to_string());
                }
                let mut flat: Vec<&str> = Vec::new();
                for &c in &consts {
                    flat.extend(c.split_whitespace());
                }
                let limit = flat.len().min(24);
                for idx in 0..limit {
                    let w = flat[idx];
                    if w.starts_with('-') || !looks_like_command_word(w) {
                        continue;
                    }
                    let rest: Vec<GateToken> = flat[idx + 1..]
                        .iter()
                        .map(|s| GateToken::from_text(s))
                        .collect();
                    if let Some(inner) = classify_named_command(w, &rest, false, depth + 1) {
                        return Some(format!("start-process launches: {inner}"));
                    }
                }
                return None;
            }
            "invoke-webrequest" | "invoke-restmethod" => {
                if test_gate_flag(tokens, "outfile", 1) {
                    return Some(format!("{n} -OutFile overwrites a file"));
                }
                if let Some(method) = get_gate_flag_value(tokens, "method", 1) {
                    if method.eq_ignore_ascii_case("delete") {
                        return Some(format!("{n} sends a DELETE request"));
                    }
                }
                return None;
            }
            _ => {}
        }

        if matches!(verb, "set" | "new" | "rename" | "move" | "copy") {
            if lower.iter().any(|w| is_registry_path(w)) {
                return Some(format!("{n} writes to the registry"));
            }
            if lower.iter().any(|w| is_alias_or_function_path(w)) {
                return Some(format!("{n} redefines a command name"));
            }
        }
        if !is_readonly_verb(verb) && test_gate_flag(tokens, "force", 2) {
            return Some(format!("{n} -Force overrides a safety check"));
        }
        return None;
    }

    // ---- Native programs ----
    if let Some(reason) = native_always_reason(n) {
        return Some(format!("{n} {reason}"));
    }
    if n.starts_with("pwsh") || n.starts_with("powershell") {
        return Some(format!("{n} starts a nested shell the gate cannot inspect"));
    }
    if n.starts_with("mkfs") {
        return Some(format!("{n} formats a filesystem"));
    }

    if let Some((base_interp, letters)) = interpreter_letters(n) {
        for t in tokens {
            let txt = t.text.as_str();
            if matches!(
                txt,
                "--eval" | "--command" | "--print" | "--exec" | "--execute" | "-"
            ) {
                return Some(format!("{n} runs inline code the gate cannot inspect"));
            }
            if base_interp == "deno" && txt == "eval" {
                return Some(format!("{n} runs inline code the gate cannot inspect"));
            }
            if !letters.is_empty() && txt.starts_with('-') && !txt.starts_with("--") && txt.len() >= 2
            {
                let rest = &txt[1..];
                // Case 1: pure short-flag cluster (1..=4 ASCII letters) containing an eval letter
                if rest.len() <= 4
                    && rest.bytes().all(|b| b.is_ascii_alphabetic())
                    && rest.chars().any(|c| letters.contains(c))
                {
                    return Some(format!("{n} runs inline code the gate cannot inspect"));
                }
                // Case 2: attached inline payload like -c"import os" or -pe'unlink'
                let mut prefix_len = 0usize;
                for c in rest.chars() {
                    if letters.contains(c) && prefix_len <= 3 {
                        return Some(format!("{n} runs inline code the gate cannot inspect"));
                    }
                    if c.is_ascii_alphabetic() {
                        prefix_len += 1;
                    } else {
                        break;
                    }
                }
            }
        }
        let has_script_arg = tokens
            .iter()
            .any(|t| t.kind != TokenKind::Param && t.flag.is_none());
        if piped && !has_script_arg {
            return Some(format!("{n} reads its program from the pipeline"));
        }
        return None;
    }

    if is_wrapper(n) {
        for (i, t) in tokens.iter().enumerate() {
            if t.kind == TokenKind::Dyn {
                return Some(format!(
                    "{n} runs a command that is only known at run time"
                ));
            }
            if t.kind != TokenKind::Const
                || t.flag.is_some()
                || t.text.contains('=')
                || is_duration_or_number(&t.text)
            {
                continue;
            }
            if t.text.chars().any(char::is_whitespace) {
                let parts: Vec<&str> = t.text.split_whitespace().collect();
                if let Some(&first) = parts.first() {
                    let sub_tokens: Vec<GateToken> = parts[1..]
                        .iter()
                        .map(|p| GateToken::from_text(p))
                        .collect();
                    if let Some(inner) = classify_named_command(first, &sub_tokens, false, depth + 1)
                    {
                        return Some(format!("{n} runs: {inner}"));
                    }
                }
                continue;
            }
            let rest = &tokens[i + 1..];
            if let Some(inner) = classify_named_command(&t.text, rest, false, depth + 1) {
                return Some(format!("{n} runs: {inner}"));
            }
        }
        return None;
    }

    if let Some(allowed_subs) = safe_subcommands(n) {
        if tokens.is_empty() {
            return None;
        }
        let sub = tokens
            .iter()
            .find(|t| t.kind == TokenKind::Const && t.flag.is_none() && !t.text.starts_with('/'));
        let ok = sub.is_some_and(|s| {
            let sl = s.text.to_ascii_lowercase();
            allowed_subs.contains(&sl.as_str())
        });
        if !ok {
            return Some(format!(
                "{n} is used with a subcommand that is not on its read-only list"
            ));
        }
        return None;
    }

    if n == "service" {
        if lower.iter().any(|w| w == "status" || w == "--status-all") {
            return None;
        }
        return Some("service changes the state of a system service".to_string());
    }

    if n == "find" {
        let bad = lower.iter().any(|w| {
            matches!(
                w.as_str(),
                "-delete" | "-exec" | "-execdir" | "-ok" | "-okdir" | "-fls"
            ) || (w.starts_with("-fprint")
                && w[7..]
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'_'))
        });
        if bad {
            return Some("find -delete / -exec deletes files or runs commands".to_string());
        }
        return None;
    }

    if matches!(n, "chmod" | "chown" | "chgrp") {
        for &w in &words {
            let short_r = w.starts_with('-')
                && !w.starts_with("--")
                && w[1..].bytes().all(|b| b.is_ascii_alphabetic())
                && w[1..].contains('R');
            if short_r || w == "--recursive" {
                return Some(format!("{n} -R changes permissions recursively"));
            }
        }
        return None;
    }

    if n == "robocopy" {
        if lower
            .iter()
            .any(|w| matches!(w.as_str(), "/mir" | "/purge" | "/move" | "/mov"))
        {
            return Some("robocopy deletes files at the destination or the source".to_string());
        }
        return None;
    }

    if n == "rsync" {
        if lower
            .iter()
            .any(|w| w.starts_with("--delete") || w.starts_with("--remove-source-files"))
        {
            return Some("rsync deletes files".to_string());
        }
        return None;
    }

    if n == "sed" {
        for &w in &words {
            if w == "--in-place" || w.starts_with("--in-place=") {
                return Some("sed -i overwrites files in place".to_string());
            }
            if w.starts_with('-') && !w.starts_with("--") && w.len() >= 2 {
                let rest = &w[1..];
                if rest == "i"
                    || rest.starts_with('i')
                    || (rest.bytes().all(|b| b.is_ascii_alphabetic()) && rest.contains('i'))
                {
                    return Some("sed -i overwrites files in place".to_string());
                }
            }
        }
        return None;
    }

    if matches!(n, "awk" | "gawk" | "mawk") {
        for (idx, w) in lower.iter().enumerate() {
            if w.contains("system(") || w.contains("system (") || w.contains("|&") {
                return Some(format!("{n} executes external commands"));
            }
            if (w == "-i" || w == "--include")
                && idx + 1 < lower.len()
                && lower[idx + 1] == "inplace"
            {
                return Some(format!("{n} -i inplace overwrites files in place"));
            }
        }
        return None;
    }

    if n == "git" {
        return classify_git(&words, has_dynamic);
    }

    if n == "curl" {
        for (idx, &w) in words.iter().enumerate() {
            if w == "--output"
                || w.starts_with("--output=")
                || w == "--output-dir"
                || w.starts_with("--output-dir=")
                || w == "--remote-name"
                || w == "--remote-name-all"
            {
                return Some("curl writes its download to a file".to_string());
            }
            if w == "-T" || w == "--upload-file" || w.starts_with("--upload-file=") {
                return Some("curl uploads a file".to_string());
            }
            if w.starts_with('-') && !w.starts_with("--") && w.len() >= 2 {
                let rest = &w[1..];
                if rest.starts_with('o')
                    || rest.starts_with('O')
                    || (rest.bytes().all(|b| b.is_ascii_alphabetic())
                        && (rest.contains('o') || rest.contains('O')))
                {
                    return Some("curl writes its download to a file".to_string());
                }
            }
            let wl = w.to_ascii_lowercase();
            if wl == "-xdelete"
                || wl == "--request=delete"
                || ((w == "-X" || wl == "--request")
                    && idx + 1 < lower.len()
                    && lower[idx + 1] == "delete")
            {
                return Some("curl sends a DELETE request".to_string());
            }
        }
    }

    if n == "wget" {
        for &w in &words {
            if w == "--output-document" || w.starts_with("--output-document=") {
                return Some("wget writes its download to a file".to_string());
            }
            if w.starts_with('-') && !w.starts_with("--") && w.len() >= 2 {
                let rest = &w[1..];
                if rest.starts_with('O')
                    || (rest.bytes().all(|b| b.is_ascii_alphabetic()) && rest.contains('O'))
                {
                    return Some("wget writes its download to a file".to_string());
                }
            }
        }
    }

    if !is_readonly_native(n) {
        for (i, w) in lower.iter().enumerate() {
            if is_destructive_word(w) {
                return Some(format!(
                    "{n} is called with the destructive-sounding argument '{w}'"
                ));
            }
            let b = bare_name(w);
            if is_shell(&b) || b.starts_with("pwsh") || b.starts_with("powershell") {
                for next_arg in &lower[i + 1..] {
                    if is_shell_exec_flag(next_arg) {
                        return Some(format!("{n} hands a command line to the shell '{b}'"));
                    }
                }
            }
        }
        for &c in &consts {
            let parts: Vec<&str> = c.split_whitespace().collect();
            if parts.len() < 2 || !looks_like_command_word(parts[0]) {
                continue;
            }
            let part_tokens: Vec<GateToken> = parts[1..]
                .iter()
                .map(|p| GateToken::from_text(p))
                .collect();
            if let Some(inner) = classify_named_command(parts[0], &part_tokens, false, depth + 1) {
                return Some(format!("{n} is given a command line: {inner}"));
            }
        }
    }

    None
}

// ============================================================================================
// Standalone PowerShell Command Lexer / AST / DFA Classifier
// ============================================================================================

#[derive(Debug, Clone)]
enum LexItem {
    Word { text: String, kind: TokenKind },
    Op(String),
    Newline,
    Pipe,
    Semi,
    AndAnd,
    OrOr,
    LParen,
    RParen,
    SubExprOpen, // $(
    LBrace,
    RBrace,
    Redir { append: bool },
}

fn push_unique(reasons: &mut Vec<String>, seen: &mut HashSet<String>, reason: String) {
    if seen.insert(reason.clone()) {
        reasons.push(reason);
    }
}

fn is_ident_char(c: char) -> bool {
    c.is_ascii_alphanumeric() || c == '_'
}

fn scan_expression_hazards(
    src: &str,
    reasons: &mut Vec<String>,
    seen: &mut HashSet<String>,
) -> Result<(), String> {
    let chars: Vec<char> = src.chars().collect();
    let len = chars.len();
    let mut i = 0usize;
    let mut paren_depth = 0i32;
    let mut brace_depth = 0i32;
    let mut bracket_depth = 0i32;

    while i < len {
        let c = chars[i];
        // Line comment
        if c == '#' {
            while i < len && chars[i] != '\n' {
                i += 1;
            }
            continue;
        }
        // Block comment <# ... #>
        if c == '<' && i + 1 < len && chars[i + 1] == '#' {
            i += 2;
            let mut closed = false;
            while i + 1 < len {
                if chars[i] == '#' && chars[i + 1] == '>' {
                    i += 2;
                    closed = true;
                    break;
                }
                i += 1;
            }
            if !closed {
                return Err("unterminated block comment".to_string());
            }
            continue;
        }
        // Single-quoted string
        if c == '\'' {
            i += 1;
            let mut closed = false;
            while i < len {
                if chars[i] == '\'' {
                    if i + 1 < len && chars[i + 1] == '\'' {
                        i += 2;
                        continue;
                    }
                    i += 1;
                    closed = true;
                    break;
                }
                i += 1;
            }
            if !closed {
                return Err("unterminated single-quoted string".to_string());
            }
            continue;
        }
        // Double-quoted string: scan embedded $(...) subexpressions & $alias:/$function: drives
        if c == '"' {
            i += 1;
            let mut closed = false;
            while i < len {
                if chars[i] == '`' && i + 1 < len {
                    i += 2;
                    continue;
                }
                if chars[i] == '"' {
                    i += 1;
                    closed = true;
                    break;
                }
                if chars[i] == '$' && i + 1 < len && chars[i + 1] == '(' {
                    let sub_start = i + 2;
                    let mut depth = 1i32;
                    let mut j = sub_start;
                    while j < len && depth > 0 {
                        match chars[j] {
                            '(' => depth += 1,
                            ')' => depth -= 1,
                            '\'' => {
                                j += 1;
                                while j < len {
                                    if chars[j] == '\'' {
                                        if j + 1 < len && chars[j + 1] == '\'' {
                                            j += 2;
                                            continue;
                                        }
                                        break;
                                    }
                                    j += 1;
                                }
                            }
                            '"' => {
                                j += 1;
                                while j < len {
                                    if chars[j] == '`' && j + 1 < len {
                                        j += 2;
                                        continue;
                                    }
                                    if chars[j] == '"' {
                                        break;
                                    }
                                    j += 1;
                                }
                            }
                            _ => {}
                        }
                        if depth > 0 {
                            j += 1;
                        }
                    }
                    if depth != 0 {
                        return Err("unterminated subexpression in string".to_string());
                    }
                    let inner: String = chars[sub_start..j].iter().collect();
                    for r in classify_command(&inner) {
                        push_unique(reasons, seen, r);
                    }
                    i = j + 1;
                    continue;
                }
                i += 1;
            }
            if !closed {
                return Err("unterminated double-quoted string".to_string());
            }
            continue;
        }

        // Track delimiters
        match c {
            '(' => paren_depth += 1,
            ')' => {
                paren_depth -= 1;
                if paren_depth < 0 {
                    return Err("unexpected ')'".to_string());
                }
            }
            '{' => brace_depth += 1,
            '}' => {
                brace_depth -= 1;
                if brace_depth < 0 {
                    return Err("unexpected '}'".to_string());
                }
            }
            '[' => bracket_depth += 1,
            ']' => {
                bracket_depth -= 1;
                if bracket_depth < 0 {
                    return Err("unexpected ']'".to_string());
                }
            }
            _ => {}
        }

        // $alias:x or $function:x or ${alias:x} or ${function:x}
        if c == '$' {
            let mut j = i + 1;
            let braced = j < len && chars[j] == '{';
            if braced {
                j += 1;
            }
            let start = j;
            while j < len && is_ident_char(chars[j]) {
                j += 1;
            }
            if j < len && chars[j] == ':' {
                let drive: String = chars[start..j].iter().collect();
                let dl = drive.to_ascii_lowercase();
                if dl == "alias" {
                    push_unique(
                        reasons,
                        seen,
                        "uses the alias: drive, which can redefine command names".to_string(),
                    );
                } else if dl == "function" {
                    push_unique(
                        reasons,
                        seen,
                        "uses the function: drive, which can redefine command names".to_string(),
                    );
                }
            }
        }

        // Static member call ::
        if c == ':' && i + 1 < len && chars[i + 1] == ':' {
            // Check LHS immediately before ::
            let mut b = i;
            while b > 0 && chars[b - 1].is_whitespace() {
                b -= 1;
            }
            let lhs_type = if b > 0 && chars[b - 1] == ']' {
                // Find matching '['
                let mut depth = 0i32;
                let mut k = b;
                let mut found = None;
                while k > 0 {
                    k -= 1;
                    if chars[k] == ']' {
                        depth += 1;
                    } else if chars[k] == '[' {
                        depth -= 1;
                        if depth == 0 {
                            found = Some(k);
                            break;
                        }
                    }
                }
                found.map(|start| chars[start + 1..b - 1].iter().collect::<String>())
            } else {
                None
            };

            // Check RHS after ::
            let mut a = i + 2;
            while a < len && chars[a].is_whitespace() {
                a += 1;
            }
            if a < len && (chars[a] == '(' || chars[a] == '$') {
                // Dynamic static member e.g. [IO.File]::("Del"+"ete")("x")
                push_unique(
                    reasons,
                    seen,
                    "calls a method whose name is only known at run time".to_string(),
                );
            } else {
                let m_start = a;
                while a < len && is_ident_char(chars[a]) {
                    a += 1;
                }
                let member: String = chars[m_start..a].iter().collect();
                let mut a_ws = a;
                while a_ws < len && chars[a_ws].is_whitespace() {
                    a_ws += 1;
                }
                if !member.is_empty() && a_ws < len && chars[a_ws] == '(' {
                    // Static method invocation!
                    match lhs_type {
                        Some(ref tname) if !tname.contains('$') && !tname.is_empty() => {
                            if !is_safe_static_call(tname, &member) {
                                push_unique(
                                    reasons,
                                    seen,
                                    format!("calls [{tname}]::{member}, which is not on the vetted list"),
                                );
                            }
                        }
                        _ => {
                            push_unique(
                                reasons,
                                seen,
                                "calls a static method on a type that is only known at run time"
                                    .to_string(),
                            );
                        }
                    }
                }
            }
            i += 2;
            continue;
        }

        // Instance member invocation: .Method(...) or .$var(...)
        if c == '.' && i > 0 {
            let prev = chars[i - 1];
            // Must follow an expression end (')', ']', identifier, quote, '}') and not be a path like ./file or ..
            let expr_end = matches!(prev, ')' | ']' | '}' | '"' | '\'') || is_ident_char(prev);
            if expr_end && i + 1 < len {
                let next = chars[i + 1];
                if next == '$' || next == '(' {
                    // Check if followed by '(' (invocation like .$m())
                    let mut j = i + 2;
                    while j < len && (is_ident_char(chars[j]) || chars[j] == ')') {
                        j += 1;
                    }
                    if j < len && chars[j] == '(' {
                        push_unique(
                            reasons,
                            seen,
                            "calls a method whose name is only known at run time".to_string(),
                        );
                    }
                } else if next.is_ascii_alphabetic() || next == '_' {
                    let m_start = i + 1;
                    let mut j = m_start;
                    while j < len && is_ident_char(chars[j]) {
                        j += 1;
                    }
                    let member: String = chars[m_start..j].iter().collect();
                    let mut j_ws = j;
                    while j_ws < len && chars[j_ws].is_whitespace() {
                        j_ws += 1;
                    }
                    if j_ws < len && chars[j_ws] == '(' {
                        // Extract first argument inside (...)
                        let arg_start = j_ws + 1;
                        let mut k = arg_start;
                        while k < len && chars[k].is_whitespace() {
                            k += 1;
                        }
                        let has_args = k < len && chars[k] != ')';
                        if is_member_denied(&member) {
                            push_unique(reasons, seen, format!("calls the method .{member}()"));
                        } else if (member.eq_ignore_ascii_case("foreach")
                            || member.eq_ignore_ascii_case("where"))
                            && has_args
                        {
                            // Extract first argument token
                            if chars[k] == '"' || chars[k] == '\'' {
                                let q = chars[k];
                                let s0 = k + 1;
                                let mut s1 = s0;
                                while s1 < len && chars[s1] != q {
                                    s1 += 1;
                                }
                                let lit: String = chars[s0..s1].iter().collect();
                                // Check if followed by '+' (concatenation like 'Del'+'ete') or contains '$'
                                let mut after = s1 + 1;
                                while after < len && chars[after].is_whitespace() {
                                    after += 1;
                                }
                                let is_concat = after < len && chars[after] == '+';
                                let is_interp = q == '"' && lit.contains('$');
                                if is_concat || is_interp {
                                    push_unique(
                                        reasons,
                                        seen,
                                        format!("calls a dynamically chosen member through .{member}()"),
                                    );
                                } else if is_member_denied(&lit) {
                                    push_unique(
                                        reasons,
                                        seen,
                                        format!("calls the method .{lit}() through .{member}()"),
                                    );
                                }
                            } else if chars[k] != '{' {
                                push_unique(
                                    reasons,
                                    seen,
                                    format!("calls a dynamically chosen member through .{member}()"),
                                );
                            }
                        } else if member.eq_ignore_ascii_case("gettype") && has_args {
                            push_unique(
                                reasons,
                                seen,
                                "looks up a type by name at run time".to_string(),
                            );
                        }
                    }
                }
            }
        }

        i += 1;
    }

    if paren_depth != 0 || brace_depth != 0 || bracket_depth != 0 {
        return Err("unbalanced delimiter".to_string());
    }
    Ok(())
}

fn lex_powershell(src: &str) -> Result<Vec<LexItem>, String> {
    let chars: Vec<char> = src.chars().collect();
    let len = chars.len();
    let mut i = 0usize;
    let mut items = Vec::new();

    while i < len {
        let c = chars[i];
        // Backtick line continuation
        if c == '`' && i + 1 < len && (chars[i + 1] == '\n' || (chars[i + 1] == '\r' && i + 2 < len && chars[i + 2] == '\n')) {
            i += if chars[i + 1] == '\r' { 3 } else { 2 };
            continue;
        }
        if c == ' ' || c == '\t' || c == '\r' {
            i += 1;
            continue;
        }
        if c == '\n' {
            items.push(LexItem::Newline);
            i += 1;
            continue;
        }
        // Line comment
        if c == '#' {
            while i < len && chars[i] != '\n' {
                i += 1;
            }
            continue;
        }
        // Block comment
        if c == '<' && i + 1 < len && chars[i + 1] == '#' {
            i += 2;
            let mut closed = false;
            while i + 1 < len {
                if chars[i] == '#' && chars[i + 1] == '>' {
                    i += 2;
                    closed = true;
                    break;
                }
                i += 1;
            }
            if !closed {
                return Err("unterminated block comment".to_string());
            }
            continue;
        }
        // Operators
        if c == ';' {
            items.push(LexItem::Semi);
            i += 1;
            continue;
        }
        if c == '&' && i + 1 < len && chars[i + 1] == '&' {
            items.push(LexItem::AndAnd);
            i += 2;
            continue;
        }
        if c == '|' && i + 1 < len && chars[i + 1] == '|' {
            items.push(LexItem::OrOr);
            i += 2;
            continue;
        }
        if c == '|' {
            items.push(LexItem::Pipe);
            i += 1;
            continue;
        }
        if c == '$' && i + 1 < len && chars[i + 1] == '(' {
            items.push(LexItem::SubExprOpen);
            i += 2;
            continue;
        }
        if c == '(' {
            items.push(LexItem::LParen);
            i += 1;
            continue;
        }
        if c == ')' {
            items.push(LexItem::RParen);
            i += 1;
            continue;
        }
        if c == '{' {
            items.push(LexItem::LBrace);
            i += 1;
            continue;
        }
        if c == '}' {
            items.push(LexItem::RBrace);
            i += 1;
            continue;
        }
        if c == ',' {
            // Array literal comma separator (treated as whitespace between elements)
            i += 1;
            continue;
        }
        // Stream redirection: >, >>, 2>, 2>>, *>, 2>&1
        if c == '>'
            || ((matches!(c, '1'..='6' | '*')) && i + 1 < len && chars[i + 1] == '>')
        {
            if c != '>' {
                i += 1;
            }
            let append = i + 1 < len && chars[i + 1] == '>';
            if append {
                i += 2;
            } else {
                i += 1;
            }
            // Stream merge like 2>&1 is not a file redirection
            if !append && i < len && chars[i] == '&' {
                i += 1;
                while i < len && chars[i].is_ascii_digit() {
                    i += 1;
                }
                continue;
            }
            items.push(LexItem::Redir { append });
            continue;
        }
        // Call operator '&' or dot-source '.' (standalone)
        if c == '&' {
            items.push(LexItem::Op("&".to_string()));
            i += 1;
            continue;
        }
        // Single-quoted string
        if c == '\'' {
            i += 1;
            let mut s = String::new();
            let mut closed = false;
            while i < len {
                if chars[i] == '\'' {
                    if i + 1 < len && chars[i + 1] == '\'' {
                        s.push('\'');
                        i += 2;
                        continue;
                    }
                    i += 1;
                    closed = true;
                    break;
                }
                s.push(chars[i]);
                i += 1;
            }
            if !closed {
                return Err("unterminated single-quoted string".to_string());
            }
            items.push(LexItem::Word {
                text: s,
                kind: TokenKind::Const,
            });
            continue;
        }
        // Double-quoted string
        if c == '"' {
            i += 1;
            let mut s = String::new();
            let mut has_var = false;
            let mut closed = false;
            while i < len {
                if chars[i] == '`' && i + 1 < len {
                    s.push(chars[i + 1]);
                    i += 2;
                    continue;
                }
                if chars[i] == '"' {
                    i += 1;
                    closed = true;
                    break;
                }
                if chars[i] == '$' && i + 1 < len && (chars[i + 1] == '(' || is_ident_char(chars[i + 1]) || chars[i + 1] == '{') {
                    has_var = true;
                }
                s.push(chars[i]);
                i += 1;
            }
            if !closed {
                return Err("unterminated double-quoted string".to_string());
            }
            items.push(LexItem::Word {
                text: s,
                kind: if has_var {
                    TokenKind::Dyn
                } else {
                    TokenKind::Const
                },
            });
            continue;
        }

        // Bare word / parameter / variable / type literal
        let mut s = String::new();
        let mut bracket_d = 0i32;
        while i < len {
            let ch = chars[i];
            if ch == '[' {
                bracket_d += 1;
                s.push(ch);
                i += 1;
                continue;
            }
            if ch == ']' && bracket_d > 0 {
                bracket_d -= 1;
                s.push(ch);
                i += 1;
                continue;
            }
            if bracket_d == 0
                && (ch.is_whitespace()
                    || matches!(ch, ';' | '|' | '&' | '(' | ')' | '{' | '}' | '>' | ','))
            {
                break;
            }
            if ch == '`' && i + 1 < len {
                let next = chars[i + 1];
                if next == '\n' || next == '\r' {
                    break;
                }
                // Backtick escape inside bare word (e.g. Remove-I`tem -> Remove-Item)
                s.push(next);
                i += 2;
                continue;
            }
            s.push(ch);
            i += 1;
        }
        if s.is_empty() {
            i += 1;
            continue;
        }
        if s == "." {
            items.push(LexItem::Op(".".to_string()));
            continue;
        }
        let kind = if s.eq_ignore_ascii_case("$null") {
            TokenKind::Null
        } else if s.starts_with('$') || s.starts_with('@') {
            TokenKind::Dyn
        } else if s.chars().next().is_some_and(is_unicode_dash) && s.len() > 1 {
            // Parameter like -Recurse, -Force:$true, --hard
            if s.starts_with("--") {
                TokenKind::Const
            } else {
                TokenKind::Param
            }
        } else {
            TokenKind::Const
        };
        items.push(LexItem::Word { text: s, kind });
    }
    Ok(items)
}

fn eval_lex_slice(
    items: &[LexItem],
    reasons: &mut Vec<String>,
    seen: &mut HashSet<String>,
) -> Result<(), String> {
    // Split into top-level statement segments separated by ;, &&, ||, Newline
    let mut seg_start = 0usize;
    let mut idx = 0usize;
    let mut depth = 0i32;

    let mut segments: Vec<(usize, usize)> = Vec::new();
    while idx < items.len() {
        match items[idx] {
            LexItem::LParen | LexItem::SubExprOpen | LexItem::LBrace => depth += 1,
            LexItem::RParen | LexItem::RBrace => depth -= 1,
            LexItem::Semi | LexItem::AndAnd | LexItem::OrOr | LexItem::Newline if depth == 0 => {
                if seg_start < idx {
                    segments.push((seg_start, idx));
                }
                seg_start = idx + 1;
            }
            _ => {}
        }
        idx += 1;
    }
    if seg_start < items.len() {
        segments.push((seg_start, items.len()));
    }

    for (s, e) in segments {
        eval_pipeline(&items[s..e], reasons, seen)?;
    }
    Ok(())
}

fn eval_pipeline(
    items: &[LexItem],
    reasons: &mut Vec<String>,
    seen: &mut HashSet<String>,
) -> Result<(), String> {
    let mut stages: Vec<&[LexItem]> = Vec::new();
    let mut start = 0usize;
    let mut depth = 0i32;
    let mut trailing_pipe = false;

    for (i, it) in items.iter().enumerate() {
        match it {
            LexItem::LParen | LexItem::SubExprOpen | LexItem::LBrace => depth += 1,
            LexItem::RParen | LexItem::RBrace => depth -= 1,
            LexItem::Pipe if depth == 0 => {
                if start == i {
                    return Err("empty pipeline stage".to_string());
                }
                stages.push(&items[start..i]);
                start = i + 1;
                trailing_pipe = true;
            }
            _ => {}
        }
    }
    if start < items.len() {
        stages.push(&items[start..]);
        trailing_pipe = false;
    }
    if trailing_pipe {
        return Err("trailing pipe with no command".to_string());
    }

    for (stage_idx, stage) in stages.iter().enumerate() {
        eval_stage(stage, stage_idx > 0, reasons, seen)?;
    }
    Ok(())
}

fn find_matching_close(items: &[LexItem], open_idx: usize) -> usize {
    let mut depth = 0i32;
    for (j, it) in items.iter().enumerate().skip(open_idx) {
        match it {
            LexItem::LParen | LexItem::SubExprOpen | LexItem::LBrace => depth += 1,
            LexItem::RParen | LexItem::RBrace => {
                depth -= 1;
                if depth == 0 {
                    return j;
                }
            }
            _ => {}
        }
    }
    items.len().saturating_sub(1)
}

fn eval_stage(
    items: &[LexItem],
    piped: bool,
    reasons: &mut Vec<String>,
    seen: &mut HashSet<String>,
) -> Result<(), String> {
    if items.is_empty() {
        return Ok(());
    }

    // Check `using` statement
    if let LexItem::Word { text, .. } = &items[0] {
        if text.eq_ignore_ascii_case("using") && items.len() >= 2 {
            push_unique(
                reasons,
                seen,
                "loads a module or assembly with a using statement".to_string(),
            );
            return Ok(());
        }
    }

    // Handle control-flow keywords (if/elseif/else/try/catch/finally/while/for/foreach/function/filter)
    if let LexItem::Word { text, .. } = &items[0] {
        let kw = text.to_ascii_lowercase();
        if matches!(
            kw.as_str(),
            "if" | "elseif"
                | "else"
                | "try"
                | "catch"
                | "finally"
                | "while"
                | "for"
                | "do"
                | "switch"
                | "function"
                | "filter"
                | "param"
                | "return"
                | "throw"
        ) {
            let mut j = 1usize;
            while j < items.len() {
                match &items[j] {
                    LexItem::LParen | LexItem::SubExprOpen | LexItem::LBrace => {
                        let close = find_matching_close(items, j);
                        if close > j + 1 {
                            eval_lex_slice(&items[j + 1..close], reasons, seen)?;
                        }
                        j = close + 1;
                    }
                    _ => j += 1,
                }
            }
            return Ok(());
        }
    }

    // Handle assignment: `$x = <rhs>`
    if items.len() >= 3 {
        if let (
            LexItem::Word { kind: TokenKind::Dyn, .. },
            LexItem::Word { text: eq, .. },
        ) = (&items[0], &items[1])
        {
            if eq == "=" {
                return eval_stage(&items[2..], false, reasons, seen);
            }
        }
    }

    // Extract redirections at top level of this stage and build effective command elements
    let mut cmd_slice: Vec<usize> = Vec::new();
    let mut i = 0usize;
    while i < items.len() {
        match &items[i] {
            LexItem::Redir { append } => {
                if !append {
                    let to_null = if i + 1 < items.len() {
                        match &items[i + 1] {
                            LexItem::Word {
                                kind: TokenKind::Null,
                                ..
                            } => true,
                            LexItem::Word {
                                kind: TokenKind::Const,
                                text,
                            } => is_null_device(text),
                            _ => false,
                        }
                    } else {
                        false
                    };
                    if !to_null {
                        push_unique(
                            reasons,
                            seen,
                            "'>' redirection overwrites a file".to_string(),
                        );
                    }
                }
                i += 2; // skip redir and its target
                continue;
            }
            LexItem::LParen | LexItem::SubExprOpen | LexItem::LBrace => {
                let close = find_matching_close(items, i);
                cmd_slice.push(i);
                // Always recursively evaluate nested blocks and subexpressions
                if close > i + 1 {
                    eval_lex_slice(&items[i + 1..close], reasons, seen)?;
                }
                i = close + 1;
                continue;
            }
            _ => {
                cmd_slice.push(i);
                i += 1;
            }
        }
    }

    if cmd_slice.is_empty() {
        return Ok(());
    }

    let first_idx = cmd_slice[0];
    let mut arg_start = 1usize;
    let cmd_name: Option<String>;

    match &items[first_idx] {
        LexItem::Op(op) if op == "&" || op == "." => {
            if cmd_slice.len() < 2 {
                return Ok(());
            }
            let target_idx = cmd_slice[1];
            arg_start = 2;
            match &items[target_idx] {
                LexItem::LBrace => {
                    // & { ... } — block already walked above
                    return Ok(());
                }
                LexItem::Word {
                    text,
                    kind: TokenKind::Const,
                } => {
                    cmd_name = Some(text.clone());
                }
                _ => {
                    push_unique(
                        reasons,
                        seen,
                        "invokes a command whose name is only known at run time".to_string(),
                    );
                    return Ok(());
                }
            }
        }
        LexItem::Word {
            text,
            kind: TokenKind::Const,
        } => {
            // Skip pure expressions / type literals / numbers / ranges like [math]::Round(), 1..10, "hello".ToUpper()
            if text.starts_with('[')
                || text.contains("::")
                || text.contains("..")
                || text.chars().all(|c| c.is_ascii_digit())
            {
                return Ok(());
            }
            // If there is a method invocation or comparison expression rather than a command
            if text.contains('(') && text.contains('.') {
                return Ok(());
            }
            cmd_name = Some(text.clone());
        }
        LexItem::LParen | LexItem::SubExprOpen | LexItem::LBrace => {
            // Expression like (Get-Item x).Delete() — inner slice already evaluated, member hazards already scanned!
            return Ok(());
        }
        LexItem::Word {
            kind: TokenKind::Dyn | TokenKind::Null,
            ..
        } => {
            // Pure expression like `$env:PATH -split ";"` or `$x.Count` or `"x" >> log.txt`
            return Ok(());
        }
        _ => return Ok(()),
    }

    let Some(name) = cmd_name else {
        return Ok(());
    };

    // Build GateTokens from remaining elements in cmd_slice[arg_start..]
    let mut gate_tokens: Vec<GateToken> = Vec::new();
    for &idx in &cmd_slice[arg_start..] {
        match &items[idx] {
            LexItem::LBrace => {
                gate_tokens.push(GateToken {
                    kind: TokenKind::Block,
                    text: "{}".to_string(),
                    flag: None,
                    arg: None,
                });
            }
            LexItem::LParen | LexItem::SubExprOpen => {
                gate_tokens.push(GateToken {
                    kind: TokenKind::Dyn,
                    text: "<dynamic>".to_string(),
                    flag: None,
                    arg: None,
                });
            }
            LexItem::Word { text, kind } => match kind {
                TokenKind::Param => {
                    // Handle -Param:Value or -Param=Value
                    let stripped = text
                        .trim_start_matches(is_unicode_dash);
                    let (pname, parg) = if let Some((l, r)) = stripped.split_once(':') {
                        (l, Some(r.to_string()))
                    } else {
                        (stripped, None)
                    };
                    gate_tokens.push(GateToken {
                        kind: TokenKind::Param,
                        text: format!("-{pname}"),
                        flag: Some(pname.to_ascii_lowercase()),
                        arg: parg,
                    });
                }
                TokenKind::Const => {
                    gate_tokens.push(GateToken {
                        kind: TokenKind::Const,
                        text: text.clone(),
                        flag: extract_flag(text),
                        arg: None,
                    });
                }
                TokenKind::Null => {
                    gate_tokens.push(GateToken {
                        kind: TokenKind::Null,
                        text: "$null".to_string(),
                        flag: None,
                        arg: None,
                    });
                }
                TokenKind::Dyn => {
                    gate_tokens.push(GateToken {
                        kind: TokenKind::Dyn,
                        text: "<dynamic>".to_string(),
                        flag: None,
                        arg: None,
                    });
                }
                TokenKind::Block => {
                    gate_tokens.push(GateToken {
                        kind: TokenKind::Block,
                        text: "{}".to_string(),
                        flag: None,
                        arg: None,
                    });
                }
            },
            _ => {}
        }
    }

    if let Some(reason) = classify_named_command(&name, &gate_tokens, piped, 0) {
        push_unique(reasons, seen, reason);
    }
    Ok(())
}

pub fn classify_command(command: &str) -> Vec<String> {
    if command.trim().is_empty() {
        return Vec::new();
    }
    let mut reasons = Vec::new();
    let mut seen = HashSet::new();

    if has_disallowed_control_or_format(command) {
        push_unique(
            &mut reasons,
            &mut seen,
            "contains control or invisible formatting characters".to_string(),
        );
    }

    if let Err(err) = scan_expression_hazards(command, &mut reasons, &mut seen) {
        push_unique(
            &mut reasons,
            &mut seen,
            format!("cannot be parsed, so it cannot be checked ({err})"),
        );
        return reasons;
    }

    match lex_powershell(command) {
        Ok(items) => {
            if let Err(err) = eval_lex_slice(&items, &mut reasons, &mut seen) {
                push_unique(
                    &mut reasons,
                    &mut seen,
                    format!("cannot be parsed, so it cannot be checked ({err})"),
                );
            }
        }
        Err(err) => {
            push_unique(
                &mut reasons,
                &mut seen,
                format!("cannot be parsed, so it cannot be checked ({err})"),
            );
        }
    }

    reasons
}

pub fn classify_command_batch(batch_nul_separated: &str) -> String {
    if batch_nul_separated.is_empty() {
        return String::new();
    }
    let mut out = String::with_capacity(batch_nul_separated.len() / 2);
    for (idx, cmd) in batch_nul_separated.split('\0').enumerate() {
        if idx > 0 {
            out.push('\0');
        }
        let reasons = classify_command(cmd);
        for (ri, r) in reasons.iter().enumerate() {
            if ri > 0 {
                out.push('\n');
            }
            out.push_str(r);
        }
    }
    out
}
