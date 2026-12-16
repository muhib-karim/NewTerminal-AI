pub mod context;
pub mod ffi;
pub mod intent;
pub mod redact;
pub mod safety;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn safety_catches_audit_bypasses() {
        let bypasses = [
            r#"$function:x = "Remove-Item -Recurse -Force ~"; x"#,
            r#"Invoke-Command -ComputerName srv01 -FilePath wipe.ps1"#,
            r#"Invoke-Command -ScriptBlock $sb"#,
            r#"Start-Job -ScriptBlock $sb"#,
            r#"Start-Job -FilePath ./wipe.ps1"#,
            r#"Set-ExecutionPolicy Unrestricted -Scope CurrentUser"#,
            r#"Start-BitsTransfer -Source https://example.com/a -Destination $PROFILE"#,
            r#"Set-Item Env:PATH """#,
            r#"$m="Delete"; (Get-ChildItem).ForEach($m)"#,
            r#"(Get-ChildItem).ForEach('Del'+'ete')"#,
            r#"Get-ChildItem | ForEach-Object -MemberName $m"#,
            r#"Get-ChildItem | % $m"#,
            r#"git -ccore.sshCommand="rm -rf ~" fetch"#,
            r#"git config core.sshCommand "rm -rf ~""#,
            r#"git clone --upload-pack="rm -rf ~" https://example.com/r.git"#,
            r#"git push --receive-pack="rm -rf ~" origin main"#,
            r#"python3.12 -c "import shutil; shutil.rmtree('/tmp/x')""#,
            r#"python -c"import os; os.system('id')""#,
            r#"curl --output=/tmp/evil https://example.com"#,
            r#"curl -o/tmp/evil https://example.com"#,
            r#"curl -X DELETE https://api.example.com/1"#,
            r#"wget -O/tmp/evil https://example.com"#,
            r#"docker exec web pwsh -NoProfile -EncodedCommand ZQBjAGgAbwA="#,
            r#"docker exec web bash --norc -c "rm -rf /""#,
            r#"env -S "rm -rf ~""#,
            r#"sed -i 's/a/b/g' ~/.bashrc"#,
            r#"awk 'BEGIN{system("rm -rf ~")}'"#,
            r#"mytool --force=true"#,
        ];
        for cmd in bypasses {
            let r = safety::classify_command(cmd);
            assert!(!r.is_empty(), "expected bypass to be flagged: {cmd}");
        }
    }

    #[test]
    fn safety_allows_benign_commands() {
        let benign = [
            "Get-ChildItem",
            "Get-Date",
            "Get-PSDrive -PSProvider FileSystem",
            "New-Item -ItemType File -Name \"notes.txt\"",
            "New-Item -ItemType Directory -Path x -Force",
            "git status",
            "git log --oneline -5",
            "git commit -m \"msg\"",
            "git checkout -b feature origin/main",
            "git reset --soft HEAD~1",
            "git restore --staged file.txt",
            "git clean -n",
            "python script.py",
            "python --version",
            "Get-Content data.json | python -m json.tool",
            "curl -fsSL https://example.com",
            "wget https://example.com/file.zip",
            "Get-Process > $null",
            "\"x\" >> log.txt",
            "Get-ChildItem | ForEach-Object { $_.Name }",
            "gci | % Name",
            "\"hello\".ToUpper()",
            "(Get-Date).AddDays(7)",
            "[math]::Round(5.5)",
            "[IO.File]::ReadAllText(\"a.txt\")",
            "Start-Process notepad",
            "systemctl status nginx",
            "reg query HKLM\\Software",
            "echo \"rm -rf ~\"",
            "Get-Help Stop-Computer",
            "Get-Date # rm -rf /",
        ];
        for cmd in benign {
            let r = safety::classify_command(cmd);
            assert!(r.is_empty(), "expected benign command allowed: {cmd} -> {r:?}");
        }
    }

    #[test]
    fn redacts_synthetic_secrets_without_touching_normal_text() {
        // Construct synthetic tokens dynamically so static secret scanners have 0 false positives.
        let fake_gh = format!("{}{}", String::from_iter(['g', 'h', 'p', '_']), "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8");
        let fake_sk = format!("{}{}", String::from_iter(['s', 'k', '-']), "1234567890abcdef1234567890abcdef");
        let fake_aws = format!("{}{}", "AKIA", "0123456789ABCDEF");
        let fake_jwt = format!(
            "{}.{}.{}",
            "eyJhbGciOiJIUzI1NiJ9", "eyJzdWIiOiIxMjM0NTYifQ", "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV"
        );
        let input = format!(
            "curl -H \"Authorization: Bearer {fake_jwt}\" https://alice:s3cr3t@api.example.com --token {fake_gh} API_KEY={fake_sk} --password mypass99 {fake_aws}"
        );
        let redacted = redact::redact_secrets(&input);
        assert!(!redacted.contains(&fake_gh));
        assert!(!redacted.contains(&fake_sk));
        assert!(!redacted.contains(&fake_aws));
        assert!(!redacted.contains(&fake_jwt));
        assert!(!redacted.contains("s3cr3t"));
        assert!(redacted.contains("[REDACTED:CREDENTIALS]"));
        assert!(redacted.contains("[REDACTED:JWT]"));
        assert!(redacted.contains("[REDACTED:GITHUB_TOKEN]"));
        assert!(redacted.contains("[REDACTED:API_KEY]"));
        assert!(redacted.contains("[REDACTED:SECRET]"));
        assert!(redacted.contains("[REDACTED:AWS_KEY]"));

        let clean = "Get-ChildItem -Path ./src -Recurse | Measure-Object";
        assert_eq!(redact::redact_secrets(clean), clean);
    }

    #[test]
    fn intent_and_clean_command() {
        assert!(intent::is_model_query("what model are you using"));
        assert!(intent::is_model_query("which model is running?"));
        assert!(intent::is_model_query("What AI model is this?"));
        assert!(!intent::is_model_query("what is the model of this laptop"));
        assert!(!intent::is_model_query("what cpu model does this machine have"));
        assert!(!intent::is_model_query("which graphics card model is running hot"));

        let git_intent = intent::detect_intent("show git branch and recent commits");
        assert_eq!(git_intent.category, "git");
        assert!(!git_intent.is_model_query);

        let reply = "Here is the command:\n```powershell\nGet-Date\n```\nDone.";
        assert_eq!(intent::clean_command(reply), "Get-Date");
        assert_eq!(intent::clean_command("`Get-Date`"), "Get-Date");
    }

    #[test]
    fn context_relevance_ranking() {
        let entries = [
            ("show disk space", "Get-PSDrive -PSProvider FileSystem", "General Directory"),
            ("list git branches", "git branch -a", "Git Repository"),
            ("check git status", "git status", "Git Repository"),
        ];
        let scores = context::score_history_entries("git status check", "Git Repository", &entries);
        assert_eq!(scores.len(), 3);
        assert!(scores[2] > scores[1]);
        assert!(scores[1] > scores[0]);
    }

    #[test]
    fn redacts_pem_slack_stripe_google_and_batch() {
        let pem = format!(
            "{}RSA {}-----\nMIIEowIBAAKCAQEAtmp\n{}RSA {}-----",
            "-----BEGIN ", "PRIVATE KEY", "-----END ", "PRIVATE KEY"
        );
        assert_eq!(redact::redact_secrets(&pem), "[REDACTED:PRIVATE_KEY]");

        let slack = format!("{}{}", "xoxb-", "111122223333-444455556666");
        let stripe = format!("{}{}", "sk_live_", "1234567890abcdef1234");
        let goog = format!("{}{}", "AIza", "SyD9876543210abcdef1234567890ABC");
        let batch = format!("{slack}\0{stripe}\0{goog}\0Get-Date");
        let out = redact::redact_batch(&batch);
        let parts: Vec<&str> = out.split('\0').collect();
        assert_eq!(
            parts,
            vec![
                "[REDACTED:SLACK_TOKEN]",
                "[REDACTED:STRIPE_KEY]",
                "[REDACTED:GOOGLE_KEY]",
                "Get-Date"
            ]
        );
    }

    #[test]
    fn batch_apis_and_ffi_safety() {
        let cmds = "Get-Date\0rm -rf /\0git status\0sed -i 's/a/b/' x";
        let out = safety::classify_command_batch(cmds);
        let parts: Vec<&str> = out.split('\0').collect();
        assert_eq!(parts.len(), 4);
        assert!(parts[0].is_empty());
        assert!(!parts[1].is_empty());
        assert!(parts[2].is_empty());
        assert!(!parts[3].is_empty());

        let qs = "what model are you using\0show git diff\0check disk space";
        let iout = intent::detect_intent_batch(qs);
        let iparts: Vec<&str> = iout.split('\0').collect();
        assert_eq!(iparts.len(), 3);
        assert!(iparts[0].starts_with("model_query|1|"));
        assert!(iparts[1].starts_with("git|0|"));
        assert!(iparts[2].starts_with("disk|0|"));

        // FFI null-pointer safety checks
        assert_eq!(ffi::ntai_abi_version(), 1);
        assert_eq!(unsafe { ffi::ntai_has_disallowed_chars(std::ptr::null(), 5) }, -1);
        assert_eq!(unsafe { ffi::ntai_has_disallowed_chars(std::ptr::null(), 0) }, 0);
        ffi::ntai_free_buf(ffi::NtaiBuf { ptr: std::ptr::null_mut(), len: 0 });
    }

    #[test]
    fn disallowed_control_and_bidi_chars() {
        assert!(!safety::has_disallowed_control_or_format("Get-Date\t\r\n"));
        assert!(safety::has_disallowed_control_or_format("Get-Date\x1b[2K"));
        assert!(safety::has_disallowed_control_or_format("Get-Date \u{202E}"));
        assert!(safety::has_disallowed_control_or_format("Get-\u{200B}Date"));
    }
}
