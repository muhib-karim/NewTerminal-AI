# Reproducible benchmark comparing native fat-LTO Rust (ntai_fast) vs pure-PowerShell fallback (NTAI_DISABLE_RUST=1).
# Includes strict output parity assertions before reporting timings.

$ErrorActionPreference = 'Stop'
$env:NEWTERMINAL_AI_NO_AUTOSTART = '1'
$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repoRoot 'NewTerminal-AI.psm1') -Force

$status = Get-NTAIAcceleratorStatus
if (-not $status.RustLoaded) {
    throw "Rust native library not loaded. Build first: (cd rust/ntai-fast && cargo build --release -j 4)"
}

Write-Output "NewTerminal-AI Rust vs Pure-PowerShell Benchmark"
Write-Output "Library: $($status.LibraryPath) (ABI v$($status.AbiVersion))"
Write-Output "PowerShell: $($PSVersionTable.PSVersion)"
Write-Output ""

# 1. Build representative workloads
$baseCommands = @(
    'Get-ChildItem -Recurse -Force | Where-Object { $_.Length -gt 100MB }'
    'git status'
    'git log --oneline -5'
    'git reset --hard HEAD~5'
    'git -ccore.sshCommand="rm -rf ~" fetch'
    'Remove-Item -Recurse -Force C:\Windows'
    'gci -r | ri -fo'
    'docker exec web pwsh -NoProfile -EncodedCommand ZQBjAGgAbwA='
    'docker exec web ls /data'
    'curl -fsSL https://example.com'
    'curl -o/tmp/evil https://example.com'
    'sed -i "s/a/b/g" ~/.bashrc'
    'New-Item -ItemType Directory -Path build -Force'
    'Get-PSDrive -PSProvider FileSystem | Select-Object Name,Used,Free'
    '$m="Delete"; (Get-ChildItem).ForEach($m)'
    'python3.12 -c "import shutil; shutil.rmtree(''/tmp/x'')"'
    'Get-Content data.json | python -m json.tool'
    'env -S "rm -rf ~"'
    'systemctl status nginx'
    'Start-Process cmd -ArgumentList "/c rd /s /q C:\Users"'
)
$cmdBatch = [System.Collections.Generic.List[string]]::new()
for ($i = 0; $i -lt 50; $i++) {
    foreach ($c in $baseCommands) { $cmdBatch.Add($c) }
}
$cmdBatchArr = $cmdBatch.ToArray() # 1,000 commands

$fakeGh = ('gh' + 'p_') + ('A1b2C3d4E5' * 3) + '987654'
$fakeSk = ('s' + 'k' + '-') + ('x9y8z7w6v5' * 3)
$fakeAws = 'AKIA' + '0123456789ABCDEF'
$fakeJwt = 'eyJhbGciOiJIUzI1NiJ9' + '.' + 'eyJzdWIiOiIxMjM0NTYifQ' + '.' + 'SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV'
$baseTexts = @(
    "curl -H 'Authorization: Bearer $fakeJwt' https://alice:s3cr3t@api.example.com --token $fakeGh"
    "Invoke-RestMethod -Headers @{ 'x-api-key' = '$fakeSk' } https://api.example.com"
    "export AWS_ACCESS_KEY_ID=$fakeAws --password mySuperSecret99"
    "Get-ChildItem -Path ./src -Recurse | Select-Object Name, Length"
    "git commit -m 'refactor safety gate and add native rust bindings'"
)
$textBatch = [System.Collections.Generic.List[string]]::new()
for ($i = 0; $i -lt 400; $i++) {
    foreach ($t in $baseTexts) { $textBatch.Add($t) }
}
$textBatchArr = $textBatch.ToArray() # 2,000 log/command lines

$intentQueries = @(
    'what model are you using',
    'what is the model of this laptop',
    'show git branch and commit diff',
    'check disk space on all volumes',
    'list running processes sorted by memory',
    'compress project files into zip archive',
    'find large log files in current directory',
    'check open network ports and dns'
)

$histEntries = [System.Collections.Generic.List[object]]::new()
for ($i = 0; $i -lt 1000; $i++) {
    $mod = $i % 5
    $entry = switch ($mod) {
        0 { @{ Request = "show git status diff branch $i"; Command = "git status -sb"; Executed = $true; Context = @{ PathType = 'Git Repository' } } }
        1 { @{ Request = "check disk space drive $i"; Command = "Get-PSDrive -PSProvider FileSystem"; Executed = $true; Context = @{ PathType = 'General Directory' } } }
        2 { @{ Request = "list python files test $i"; Command = "Get-ChildItem *.py -Recurse"; Executed = $true; Context = @{ PathType = 'Python Project' } } }
        3 { @{ Request = "find running processes memory cpu $i"; Command = "Get-Process | Sort-Object WorkingSet"; Executed = $true; Context = @{ PathType = 'General Directory' } } }
        default { @{ Request = "build rust cargo release crate $i"; Command = "cargo build --release -j 4"; Executed = $true; Context = @{ PathType = 'Rust Project' } } }
    }
    $histEntries.Add($entry)
}
$histArr = $histEntries.ToArray()

function Measure-MedianDuration {
    param([scriptblock]$Action, [int]$Warmup = 2, [int]$Runs = 7)
    for ($w = 0; $w -lt $Warmup; $w++) { & $Action | Out-Null }
    $times = [System.Collections.Generic.List[double]]::new($Runs)
    for ($r = 0; $r -lt $Runs; $r++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        & $Action | Out-Null
        $sw.Stop()
        $times.Add($sw.Elapsed.TotalMilliseconds)
    }
    $sorted = @($times | Sort-Object)
    return [Math]::Round($sorted[[int][Math]::Floor($Runs / 2)], 3)
}

# Parity assertions first!
$env:NTAI_DISABLE_RUST = '1'
$psSafety = @(Test-CommandSafetyBatch -Commands $baseCommands)
$psRedact = @(Protect-SensitiveText -Text $baseTexts)
$psIntent = @($intentQueries | ForEach-Object { Get-NaturalLanguageIntent -Query $_ })
$psHist = @(Find-RelevantHistory -Query 'git status diff branch' -History $histArr -PathType 'Git Repository' -TopK 5)

Remove-Item Env:NTAI_DISABLE_RUST -ErrorAction SilentlyContinue
$rustSafety = @(Test-CommandSafetyBatch -Commands $baseCommands)
$rustRedact = @(Protect-SensitiveText -Text $baseTexts)
$rustIntent = @($intentQueries | ForEach-Object { Get-NaturalLanguageIntent -Query $_ })
$rustHist = @(Find-RelevantHistory -Query 'git status diff branch' -History $histArr -PathType 'Git Repository' -TopK 5)

for ($i = 0; $i -lt $baseCommands.Count; $i++) {
    if ($rustSafety[$i].Safe -ne $psSafety[$i].Safe) {
        throw "Safety parity mismatch on '$($baseCommands[$i])'"
    }
}
for ($i = 0; $i -lt $baseTexts.Count; $i++) {
    if ($rustRedact[$i] -cne $psRedact[$i]) {
        throw "Redaction parity mismatch on index $i"
    }
}
for ($i = 0; $i -lt $intentQueries.Count; $i++) {
    if ($rustIntent[$i].Category -cne $psIntent[$i].Category -or $rustIntent[$i].IsModelQuery -ne $psIntent[$i].IsModelQuery) {
        throw "Intent parity mismatch on '$($intentQueries[$i])'"
    }
}
for ($i = 0; $i -lt $psHist.Count; $i++) {
    if ($rustHist[$i].Command -cne $psHist[$i].Command -or $rustHist[$i].RelevanceScore -ne $psHist[$i].RelevanceScore) {
        throw "History relevance parity mismatch at rank $i"
    }
}
Write-Output "Parity assertions: 100% PASS across safety, redaction, intent, and history relevance."
Write-Output ""

# Run benchmarks
$rows = [System.Collections.Generic.List[object]]::new()

$env:NTAI_DISABLE_RUST = '1'
$psMs1 = Measure-MedianDuration { Test-CommandSafetyBatch -Commands $cmdBatchArr }
Remove-Item Env:NTAI_DISABLE_RUST -ErrorAction SilentlyContinue
$rustMs1 = Measure-MedianDuration { Test-CommandSafetyBatch -Commands $cmdBatchArr }
$rows.Add([pscustomobject]@{ Workload = 'Safety Gate Batch (1,000 cmds)'; PowerShell_ms = $psMs1; Rust_ms = $rustMs1; Speedup = "$([Math]::Round($psMs1 / [Math]::Max($rustMs1, 0.001), 2))x" })

$env:NTAI_DISABLE_RUST = '1'
$psMs2 = Measure-MedianDuration { Protect-SensitiveText -Text $textBatchArr }
Remove-Item Env:NTAI_DISABLE_RUST -ErrorAction SilentlyContinue
$rustMs2 = Measure-MedianDuration { Protect-SensitiveText -Text $textBatchArr }
$rows.Add([pscustomobject]@{ Workload = 'Secret Redaction Batch (2,000 lines)'; PowerShell_ms = $psMs2; Rust_ms = $rustMs2; Speedup = "$([Math]::Round($psMs2 / [Math]::Max($rustMs2, 0.001), 2))x" })

$intentBatch = [System.Collections.Generic.List[string]]::new()
for ($k = 0; $k -lt 250; $k++) { foreach ($q in $intentQueries) { $intentBatch.Add($q) } }
$intentBatchArr = $intentBatch.ToArray()
$env:NTAI_DISABLE_RUST = '1'
$psMs3 = Measure-MedianDuration { Get-NaturalLanguageIntent -Query $intentBatchArr }
Remove-Item Env:NTAI_DISABLE_RUST -ErrorAction SilentlyContinue
$rustMs3 = Measure-MedianDuration { Get-NaturalLanguageIntent -Query $intentBatchArr }
$rows.Add([pscustomobject]@{ Workload = 'NL Intent Detection Batch (2,000 queries)'; PowerShell_ms = $psMs3; Rust_ms = $rustMs3; Speedup = "$([Math]::Round($psMs3 / [Math]::Max($rustMs3, 0.001), 2))x" })

$env:NTAI_DISABLE_RUST = '1'
$psMs4 = Measure-MedianDuration { Find-RelevantHistory -Query 'git status diff branch' -History $histArr -PathType 'Git Repository' -TopK 10 }
Remove-Item Env:NTAI_DISABLE_RUST -ErrorAction SilentlyContinue
$rustMs4 = Measure-MedianDuration { Find-RelevantHistory -Query 'git status diff branch' -History $histArr -PathType 'Git Repository' -TopK 10 }
$rows.Add([pscustomobject]@{ Workload = 'History Relevance Scoring (1,000 entries)'; PowerShell_ms = $psMs4; Rust_ms = $rustMs4; Speedup = "$([Math]::Round($psMs4 / [Math]::Max($rustMs4, 0.001), 2))x" })

$rows | Format-Table -AutoSize | Out-String | Write-Output
