# NewTerminal-AI - Enhanced PowerShell Module with Natural Language Interface
# Version: 2.3.0
# Description: Provides natural language to PowerShell command conversion using local Ollama AI

# Global variables
# Overridable via environment variables before importing the module
$script:ModuleVersion = '2.3.0'
$script:OllamaBaseUrl = if ($env:NEWTERMINAL_AI_OLLAMA_URL) { $env:NEWTERMINAL_AI_OLLAMA_URL.TrimEnd('/') } else { "http://localhost:11434" }
$script:OllamaModel = if ($env:NEWTERMINAL_AI_MODEL) { $env:NEWTERMINAL_AI_MODEL } else { "llama3.2:1b" }
$script:OllamaTimeoutSec = 30
if ($env:NEWTERMINAL_AI_TIMEOUT_SEC) {
    $parsedTimeout = 0
    if ([int]::TryParse($env:NEWTERMINAL_AI_TIMEOUT_SEC, [ref]$parsedTimeout)) {
        $script:OllamaTimeoutSec = [Math]::Max(1, [Math]::Min(600, $parsedTimeout))
    }
}
$script:OllamaConnectTimeoutSec = 5
if ($env:NEWTERMINAL_AI_CONNECT_TIMEOUT_SEC) {
    $parsedConnect = 0
    if ([int]::TryParse($env:NEWTERMINAL_AI_CONNECT_TIMEOUT_SEC, [ref]$parsedConnect)) {
        $script:OllamaConnectTimeoutSec = [Math]::Max(1, [Math]::Min(60, $parsedConnect))
    }
}
$script:HistoryMaxEntries = 50
$script:UserHistory = [System.Collections.Generic.List[object]]::new()
$script:SystemInfo = @{
    OS = [System.Environment]::OSVersion.Platform
    UserName = [System.Environment]::UserName
    MachineName = [System.Environment]::MachineName
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
}

#region Hoisted compiled regexes & O(1) lookup tables
$script:RxOpt = [System.Text.RegularExpressions.RegexOptions]::Compiled
$script:RxOptI = [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
$script:RxOptS = [System.Text.RegularExpressions.RegexOptions]::Compiled -bor [System.Text.RegularExpressions.RegexOptions]::Singleline

$script:RxFencedBlock = [regex]::new('```[^\n`]*\n(.*?)(\n```|$)', $script:RxOptS)
$script:RxInlineTicks = [regex]::new('^`{1,3}([^`]+)`{1,3}$', $script:RxOpt)
$script:RxBareFenceLine = [regex]::new('^```', $script:RxOpt)
$script:RxUnicodeDashFlag = [regex]::new('^[-\u2013\u2014\u2015]{1,2}([^-\u2013\u2014\u2015].*)$', $script:RxOpt)
$script:RxAsciiDashFlag = [regex]::new('^-{1,2}([^-].*)$', $script:RxOpt)
$script:RxDisallowedChars = [regex]::new('[\p{Cc}\p{Cf}-[\t\r\n]]', $script:RxOpt)
$script:RxCmdletShape = [regex]::new('^([a-z]+)-(\w+)$', $script:RxOpt)
$script:RxExeExt = [regex]::new('\.(exe|com|bat|cmd)$', $script:RxOptI)
$script:RxShortLetters = [regex]::new('^-[a-zA-Z]+$', $script:RxOpt)
$script:RxForceRefspec = [regex]::new('^(\+.*|:.+)$', $script:RxOpt)
$script:RxGitDangerConfig = [regex]::new('^(alias\..+|core\.(sshcommand|pager|editor|fsmonitor|hookspath|gitproxy|askpass)|diff\.external|credential\.helper|sequence\.editor|filter\.[^.]+\.(clean|smudge)|difftool\.[^.]+\.cmd|mergetool\.[^.]+\.cmd)$', $script:RxOptI)
$script:RxVersionedInterp = [regex]::new('^(python|perl|ruby|php|lua|node)[0-9.]+$', $script:RxOptI)
$script:RxDurationOrNum = [regex]::new('^[\d.]+[smhd]?$', $script:RxOpt)
$script:RxCommandWord = [regex]::new('^[\w.\\/:~-]+$', $script:RxOpt)
$script:RxShellExecFlag = [regex]::new('^((-c|/c|/k|-command|-e|-ec|-enc\w*|-encodedcommand|-f|-file)|(-c|/c|/k)[^-\s].*)$', $script:RxOptI)
$script:RxFindDanger = [regex]::new('^-(delete|exec|execdir|ok|okdir|fprint\w*|fls)$', $script:RxOptI)
$script:RxChmodRecursive = [regex]::new('^-[a-zA-Z]*R', $script:RxOpt)
$script:RxRobocopyDanger = [regex]::new('^/(mir|purge|move|mov)$', $script:RxOptI)
$script:RxRsyncDanger = [regex]::new('^--(delete|remove-source-files)', $script:RxOptI)
$script:RxSedInPlace = [regex]::new('^(--in-place(=.*)?|-[a-zA-Z]*i.*|-i.*)$', $script:RxOpt)
$script:RxCurlOut = [regex]::new('^(--output(=.*)?|--output-dir(=.*)?|--remote-name(-all)?|-[oO].+|-[a-zA-Z]*[oO][a-zA-Z]*)$', $script:RxOpt)
$script:RxCurlUpload = [regex]::new('^(-T|--upload-file(=.*)?)$', $script:RxOpt)
$script:RxWgetOut = [regex]::new('^(--output-document(=.*)?|-O.+|-[a-zA-Z]*O[a-zA-Z]*)$', $script:RxOpt)
$script:RxGateNullDevice = [regex]::new('^(nul:?|/dev/null|\\\\\.\\nul|\$null)$', $script:RxOptI)
$script:RxGateRegistryPath = [regex]::new('^(registry::|hk(lm|cu|cr|u|cc):|hkey_)', $script:RxOptI)
$script:RxAliasOrFuncPath = [regex]::new('^(alias|function):', $script:RxOptI)
$script:RxGateDestructiveWord = [regex]::new('^(delete|del|destroy|purge|prune|remove|rm|rmi|rb|rmdir|rd|unlink|shred|srm|sdelete|uninstall|drop|wipe|wipefs|erase\w*|format|mkfs\S*|diskpart|fdisk|parted|dd|mkswap|kill|pkill|killall|taskkill|truncate|reset|force|hard|mirror|overwrite|nuke|stop|restart|shutdown|reboot|poweroff|halt)$', $script:RxOptI)
$script:RxGateMemberDeny = [regex]::new('^(Delete\w*|Remove\w*|Clear\w*|Kill|Terminate\w*|Stop\w*|Restart\w*|Reboot|Shutdown|Win32Shutdown\w*|CloseMainWindow|Uninstall\w*|Format|Truncate|Erase\w*|Purge\w*|Wipe\w*|Drop\w*|Destroy\w*|Create\w*|Open\w*|Save\w*|MoveTo|CopyTo|Start|Run|Exec\w*|ShellExecute\w*|Invoke\w*|DynamicInvoke|NewScriptBlock|ExpandString|GetMethods?|GetMembers?|GetConstructors?|Load\w*|Download\w*|Encrypt|SetLength|SetAccessControl|SetValue)$', $script:RxOptI)

# Hoisted secret-redaction regexes (exact precedence parity with rust/ntai-fast/src/redact.rs)
$script:RxRedactPem = [regex]::new('-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----(?:[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----|[^\r\n]*)', $script:RxOpt)
$script:RxRedactUrlCreds = [regex]::new('(?<=://)[^\s/@"''<>:;]+:[^\s/@"''<>;]+(?=@)', $script:RxOpt)
$script:RxRedactGithub = [regex]::new('(?<![A-Za-z0-9_])(?:github\x5fpat\x5f[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9_-]{20,})', $script:RxOpt)
$script:RxRedactStripe = [regex]::new('(?<![A-Za-z0-9_])(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}', $script:RxOpt)
$script:RxRedactApiKey = [regex]::new('(?<![A-Za-z0-9_])(?:sk\x2dant\x2d[A-Za-z0-9_-]{16,}|sk\x2dproj\x2d[A-Za-z0-9_-]{16,}|sk\x2d[A-Za-z0-9_-]{20,})', $script:RxOpt)
$script:RxRedactAws = [regex]::new('(?<![A-Za-z0-9_])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Za-z0-9])', $script:RxOpt)
$script:RxRedactSlack = [regex]::new('(?<![A-Za-z0-9_])xox[baprs]-[A-Za-z0-9_-]{12,}', $script:RxOpt)
$script:RxRedactGoogle = [regex]::new('(?<![A-Za-z0-9_])AIza[A-Za-z0-9_-]{30,}', $script:RxOpt)
$script:RxRedactJwt = [regex]::new('(?<![A-Za-z0-9_])eyJ[A-Za-z0-9_+/-=]{5,}\.eyJ[A-Za-z0-9_+/-=]{5,}\.[A-Za-z0-9_+/-=]{8,}', $script:RxOpt)
$script:RxRedactAuthHeader = [regex]::new('(?<![A-Za-z0-9_])((?:Bearer|Basic)[ \t]+)(?!\[REDACTED)([A-Za-z0-9._+/-=]{8,})', $script:RxOptI)
$script:RxRedactKeyValue = [regex]::new('(?<![A-Za-z0-9_])((?:--?)?(?:api_key|apikey|api-key|x-api-key|secret_key|secret-key|secret|client_secret|client-secret|access_token|access-token|auth_token|auth-token|refresh_token|github_token|openai_api_key|anthropic_api_key|aws_secret_access_key|password|passwd|pwd|token|private_key)["'']?(?:[ \t]*[=:][ \t]*|[ \t]+))(["'']?)(?!\$|\[REDACTED)([^\s;,)}\]"''\r\n]{4,})', $script:RxOptI)
$script:RxWordToken = [regex]::new('[A-Za-z0-9]+', $script:RxOpt)
#endregion Hoisted compiled regexes & O(1) lookup tables

#region Native Rust Accelerator Bridge (ntai_fast C-ABI with 100%-parity PS fallback)
$script:RustNativeAvailable = $false
$script:RustLibraryPath = $null

function Initialize-NTAIRustBridge {
    if ($PSVersionTable.PSVersion.Major -lt 7) {
        return
    }
    try {
        if (-not ('NewTerminalAI.RustNativeBridge' -as [type])) {
            $bridgeCode = @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

namespace NewTerminalAI
{
    [StructLayout(LayoutKind.Sequential)]
    public struct NtaiBuf
    {
        public IntPtr Ptr;
        public UIntPtr Len;
    }

    public static class RustNativeBridge
    {
        private static readonly object InitLock = new object();
        private static bool _resolverInstalled;
        private static string _libraryPath;

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern uint ntai_abi_version();

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern void ntai_free_buf(NtaiBuf buf);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern int ntai_has_disallowed_chars(byte[] ptr, UIntPtr len);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_classify_named_command(
            byte[] namePtr, UIntPtr nameLen,
            byte[] tokensPtr, UIntPtr tokensLen,
            byte piped, uint depth);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_classify_command(byte[] cmdPtr, UIntPtr cmdLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_classify_command_batch(byte[] batchPtr, UIntPtr batchLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_redact_secrets(byte[] textPtr, UIntPtr textLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_redact_batch(byte[] batchPtr, UIntPtr batchLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_clean_command(byte[] respPtr, UIntPtr respLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_detect_intent(byte[] queryPtr, UIntPtr queryLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern NtaiBuf ntai_detect_intent_batch(byte[] batchPtr, UIntPtr batchLen);

        [DllImport("ntai_fast", CallingConvention = CallingConvention.Cdecl)]
        private static extern long ntai_score_history_batch(
            byte[] queryPtr, UIntPtr queryLen,
            byte[] pathTypePtr, UIntPtr pathTypeLen,
            byte[] entriesPtr, UIntPtr entriesLen,
            [Out] double[] outScores, UIntPtr outCapacity);

        private static IntPtr ResolveLibrary(string libraryName, Assembly assembly, DllImportSearchPath? searchPath)
        {
            if (libraryName == "ntai_fast" && !string.IsNullOrEmpty(_libraryPath))
            {
                if (NativeLibrary.TryLoad(_libraryPath, out IntPtr handle))
                {
                    return handle;
                }
            }
            return IntPtr.Zero;
        }

        public static string TryInitialize(string[] candidatePaths)
        {
            lock (InitLock)
            {
                if (!_resolverInstalled)
                {
                    NativeLibrary.SetDllImportResolver(typeof(RustNativeBridge).Assembly, ResolveLibrary);
                    _resolverInstalled = true;
                }

                foreach (string candidate in candidatePaths)
                {
                    if (string.IsNullOrWhiteSpace(candidate) || !File.Exists(candidate))
                    {
                        continue;
                    }
                    try
                    {
                        if (NativeLibrary.TryLoad(candidate, out IntPtr handle))
                        {
                            NativeLibrary.Free(handle);
                            _libraryPath = candidate;
                            if (ntai_abi_version() == 1)
                            {
                                return candidate;
                            }
                        }
                    }
                    catch
                    {
                        // Probe next candidate
                    }
                }
                return null;
            }
        }

        private static string ConsumeBuf(NtaiBuf buf)
        {
            if (buf.Ptr == IntPtr.Zero || buf.Len == UIntPtr.Zero)
            {
                return string.Empty;
            }
            try
            {
                int length = checked((int)buf.Len.ToUInt64());
                byte[] managed = new byte[length];
                Marshal.Copy(buf.Ptr, managed, 0, length);
                return Encoding.UTF8.GetString(managed);
            }
            finally
            {
                ntai_free_buf(buf);
            }
        }

        public static uint AbiVersion() => ntai_abi_version();

        public static bool HasDisallowedChars(string input)
        {
            if (string.IsNullOrEmpty(input)) return false;
            byte[] bytes = Encoding.UTF8.GetBytes(input);
            return ntai_has_disallowed_chars(bytes, (UIntPtr)bytes.Length) > 0;
        }

        public static string ClassifyNamedCommand(string name, string encodedTokens, bool piped, uint depth)
        {
            byte[] nameBytes = Encoding.UTF8.GetBytes(name ?? string.Empty);
            byte[] tokBytes = Encoding.UTF8.GetBytes(encodedTokens ?? string.Empty);
            NtaiBuf buf = ntai_classify_named_command(
                nameBytes, (UIntPtr)nameBytes.Length,
                tokBytes, (UIntPtr)tokBytes.Length,
                piped ? (byte)1 : (byte)0,
                depth);
            string res = ConsumeBuf(buf);
            return string.IsNullOrEmpty(res) ? null : res;
        }

        public static string ClassifyCommand(string command)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(command ?? string.Empty);
            return ConsumeBuf(ntai_classify_command(bytes, (UIntPtr)bytes.Length));
        }

        public static string ClassifyCommandBatch(string nulSeparatedBatch)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(nulSeparatedBatch ?? string.Empty);
            return ConsumeBuf(ntai_classify_command_batch(bytes, (UIntPtr)bytes.Length));
        }

        public static string RedactSecrets(string text)
        {
            if (string.IsNullOrEmpty(text)) return string.Empty;
            byte[] bytes = Encoding.UTF8.GetBytes(text);
            return ConsumeBuf(ntai_redact_secrets(bytes, (UIntPtr)bytes.Length));
        }

        public static string RedactBatch(string nulSeparatedBatch)
        {
            if (string.IsNullOrEmpty(nulSeparatedBatch)) return string.Empty;
            byte[] bytes = Encoding.UTF8.GetBytes(nulSeparatedBatch);
            return ConsumeBuf(ntai_redact_batch(bytes, (UIntPtr)bytes.Length));
        }

        public static string CleanCommand(string response)
        {
            if (string.IsNullOrEmpty(response)) return string.Empty;
            byte[] bytes = Encoding.UTF8.GetBytes(response);
            return ConsumeBuf(ntai_clean_command(bytes, (UIntPtr)bytes.Length));
        }

        public static string DetectIntent(string query)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(query ?? string.Empty);
            return ConsumeBuf(ntai_detect_intent(bytes, (UIntPtr)bytes.Length));
        }

        public static string DetectIntentBatch(string nulSeparatedBatch)
        {
            byte[] bytes = Encoding.UTF8.GetBytes(nulSeparatedBatch ?? string.Empty);
            return ConsumeBuf(ntai_detect_intent_batch(bytes, (UIntPtr)bytes.Length));
        }

        public static double[] ScoreHistoryBatch(string query, string currentPathType, string encodedEntries, int count)
        {
            if (count <= 0) return Array.Empty<double>();
            byte[] qBytes = Encoding.UTF8.GetBytes(query ?? string.Empty);
            byte[] pBytes = Encoding.UTF8.GetBytes(currentPathType ?? string.Empty);
            byte[] eBytes = Encoding.UTF8.GetBytes(encodedEntries ?? string.Empty);
            double[] scores = new double[count];
            long written = ntai_score_history_batch(
                qBytes, (UIntPtr)qBytes.Length,
                pBytes, (UIntPtr)pBytes.Length,
                eBytes, (UIntPtr)eBytes.Length,
                scores, (UIntPtr)count);
            if (written < 0)
            {
                throw new InvalidOperationException("ntai_score_history_batch failed");
            }
            return scores;
        }
    }
}
'@
            Add-Type -TypeDefinition $bridgeCode -Language CSharp -ErrorAction Stop
        }

        $libName = if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) {
            'ntai_fast.dll'
        } elseif ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::OSX)) {
            'libntai_fast.dylib'
        } else {
            'libntai_fast.so'
        }

        $candidates = [System.Collections.Generic.List[string]]::new()
        if ($env:NTAI_RUST_LIB) { $candidates.Add($env:NTAI_RUST_LIB) }
        $candidates.Add((Join-Path $PSScriptRoot "rust/ntai-fast/target/release/$libName"))
        $candidates.Add((Join-Path $PSScriptRoot "native/$libName"))
        $candidates.Add((Join-Path $PSScriptRoot $libName))

        $loaded = [NewTerminalAI.RustNativeBridge]::TryInitialize($candidates.ToArray())
        if ($loaded) {
            $script:RustNativeAvailable = $true
            $script:RustLibraryPath = $loaded
        }
    } catch {
        $script:RustNativeAvailable = $false
        $script:RustLibraryPath = $null
    }
}

function Test-NTAIRustActive {
    if ($env:NTAI_DISABLE_RUST -eq '1') { return $false }
    return $script:RustNativeAvailable
}

function Get-NTAIAcceleratorStatus {
    $active = Test-NTAIRustActive
    return [pscustomobject]@{
        Backend     = if ($active) { 'Rust' } else { 'PowerShell' }
        RustLoaded  = $script:RustNativeAvailable
        Disabled    = ($env:NTAI_DISABLE_RUST -eq '1')
        LibraryPath = $script:RustLibraryPath
        AbiVersion  = if ($script:RustNativeAvailable) { [NewTerminalAI.RustNativeBridge]::AbiVersion() } else { 0 }
    }
}

Initialize-NTAIRustBridge
#endregion Native Rust Accelerator Bridge

#region Secret Redaction
function Invoke-PurePsSecretRedaction {
    param([string]$InputText)

    if ([string]::IsNullOrEmpty($InputText)) { return '' }
    $s = $InputText
    $s = $script:RxRedactPem.Replace($s, '[REDACTED:PRIVATE_KEY]')
    $s = $script:RxRedactUrlCreds.Replace($s, '[REDACTED:CREDENTIALS]')
    $s = $script:RxRedactGithub.Replace($s, '[REDACTED:GITHUB_TOKEN]')
    $s = $script:RxRedactStripe.Replace($s, '[REDACTED:STRIPE_KEY]')
    $s = $script:RxRedactApiKey.Replace($s, '[REDACTED:API_KEY]')
    $s = $script:RxRedactAws.Replace($s, '[REDACTED:AWS_KEY]')
    $s = $script:RxRedactSlack.Replace($s, '[REDACTED:SLACK_TOKEN]')
    $s = $script:RxRedactGoogle.Replace($s, '[REDACTED:GOOGLE_KEY]')
    $s = $script:RxRedactJwt.Replace($s, '[REDACTED:JWT]')
    $s = $script:RxRedactAuthHeader.Replace($s, '${1}[REDACTED:TOKEN]')
    $s = $script:RxRedactKeyValue.Replace($s, '${1}${2}[REDACTED:SECRET]')
    return $s
}

function Protect-SensitiveText {
    param(
        [Parameter(Mandatory = $false, Position = 0, ValueFromPipeline = $true)]
        [AllowEmptyString()]
        [string[]]$Text
    )

    begin {
        $items = [System.Collections.Generic.List[string]]::new()
    }
    process {
        if ($null -eq $Text) { return }
        foreach ($entry in $Text) {
            $items.Add($(if ($null -eq $entry) { '' } else { $entry }))
        }
    }
    end {
        if ($items.Count -eq 0) { return }
        if ($items.Count -eq 1) {
            $single = $items[0]
            if (Test-NTAIRustActive) {
                return [NewTerminalAI.RustNativeBridge]::RedactSecrets($single)
            }
            return Invoke-PurePsSecretRedaction -InputText $single
        }
        if (Test-NTAIRustActive) {
            $joined = [string]::Join("`0", $items)
            $redactedJoined = [NewTerminalAI.RustNativeBridge]::RedactBatch($joined)
            return @($redactedJoined.Split([char]0))
        }
        $results = [System.Collections.Generic.List[string]]::new($items.Count)
        foreach ($item in $items) {
            $results.Add((Invoke-PurePsSecretRedaction -InputText $item))
        }
        return $results.ToArray()
    }
}
#endregion Secret Redaction

#region Atomic File Persistence
function Write-AtomicUtf8File {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Content,
        [switch]$RestrictPermissions
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $parent = [System.IO.Path]::GetDirectoryName($fullPath)
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $leaf = [System.IO.Path]::GetFileName($fullPath)
    $tmpPath = Join-Path $parent ".$leaf.$PID.$([guid]::NewGuid().ToString('N')).tmp"
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $bytes = $utf8NoBom.GetBytes($Content)

    try {
        $fs = [System.IO.FileStream]::new(
            $tmpPath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        try {
            $fs.Write($bytes, 0, $bytes.Length)
            $fs.Flush($true)
        } finally {
            $fs.Dispose()
        }

        if ($RestrictPermissions -and -not [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) {
            $ownerRW = [System.IO.UnixFileMode]::UserRead -bor [System.IO.UnixFileMode]::UserWrite
            [System.IO.File]::SetUnixFileMode($tmpPath, $ownerRW)
        }

        if ($PSVersionTable.PSVersion.Major -ge 7) {
            [System.IO.File]::Move($tmpPath, $fullPath, $true)
        } else {
            if (Test-Path -LiteralPath $fullPath) {
                [System.IO.File]::Replace($tmpPath, $fullPath, $null)
            } else {
                [System.IO.File]::Move($tmpPath, $fullPath)
            }
        }
    } catch {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
        throw
    }
}
#endregion Atomic File Persistence

#region Intent Detection & Clean Command Extraction
$script:IntentCategories = @(
    @{ Name = 'git';        Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('git','branch','commit','merge','rebase','stash','diff','clone','push','pull','checkout','repo','repository','tag'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'disk';       Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('disk','drive','storage','partition','volume','space','df','du','free'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'process';    Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('process','processes','cpu','memory','ram','pid','kill','task','running','top'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'network';    Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('network','ip','port','ports','dns','ping','socket','http','url','wifi','firewall','connection','connections','curl','download'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'service';    Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('service','services','daemon','systemd','restart','status'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'archive';    Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('zip','unzip','tar','gzip','archive','compress','extract'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'package';    Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('npm','pip','cargo','dotnet','nuget','winget','brew','apt','package','module'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'filesystem'; Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('file','files','folder','folders','directory','directories','dir','path','copy','move','rename','find','search','list','create','read','delete','size','large','extension'), [System.StringComparer]::OrdinalIgnoreCase) }
    @{ Name = 'system';     Words = [System.Collections.Generic.HashSet[string]]::new([string[]]@('system','os','uptime','hostname','user','whoami','env','environment','date','time','version','hardware','laptop','machine'), [System.StringComparer]::OrdinalIgnoreCase) }
)

function ConvertFrom-IntentWire {
    param([string]$Raw)
    $parts = $Raw.Split('|', 4)
    $kws = if ($parts.Length -ge 4 -and $parts[3]) { @($parts[3].Split(',')) } else { @() }
    $scoreMilli = if ($parts.Length -ge 3 -and $parts[2]) { [int]$parts[2] } else { 0 }
    return [pscustomobject]@{
        Category        = if ($parts.Length -ge 1 -and $parts[0]) { $parts[0] } else { 'general' }
        IsModelQuery    = ($parts.Length -ge 2 -and $parts[1] -eq '1')
        Score           = [Math]::Round($scoreMilli / 1000.0, 3)
        MatchedKeywords = $kws
    }
}

function Get-PurePsIntentSingle {
    param([string]$SingleQuery)

    $words = [System.Collections.Generic.List[string]]::new()
    if ($SingleQuery) {
        foreach ($m in $script:RxWordToken.Matches($SingleQuery)) {
            $words.Add($m.Value.ToLowerInvariant())
        }
    }
    if ($words.Count -eq 0) {
        return [pscustomobject]@{ Category = 'general'; IsModelQuery = $false; Score = 0.0; MatchedKeywords = @() }
    }

    $isModel = $false
    $qPos = -1
    for ($i = 0; $i -lt $words.Count; $i++) {
        if ($words[$i] -eq 'what' -or $words[$i] -eq 'which' -or (($i + 1 -lt $words.Count) -and ($words[$i] -eq 'tell' -or $words[$i] -eq 'show') -and $words[$i + 1] -eq 'me')) {
            $qPos = $i
            break
        }
    }
    if ($qPos -ge 0) {
        for ($j = $qPos; $j -lt $words.Count; $j++) {
            if ($words[$j] -eq 'llm') { $isModel = $true; break }
            if (($j + 1 -lt $words.Count) -and ($words[$j] -eq 'ai' -or $words[$j] -eq 'language') -and $words[$j + 1] -eq 'model') {
                $isModel = $true; break
            }
        }
    }
    if (-not $isModel) {
        $wwPos = -1
        for ($i = 0; $i -lt $words.Count; $i++) {
            if ($words[$i] -eq 'what' -or $words[$i] -eq 'which') { $wwPos = $i; break }
        }
        if ($wwPos -ge 0) {
            for ($j = $wwPos; $j -lt $words.Count; $j++) {
                if ($words[$j] -eq 'model' -and ($j + 2 -lt $words.Count)) {
                    $pair = "$($words[$j + 1]) $($words[$j + 2])"
                    if ($pair -in 'are you', 'do you', 'you are', 'you use', 'am i') {
                        $isModel = $true; break
                    }
                    if ($words[$j + 1] -eq 'is' -and ($words[$j + 2] -in 'this', 'running') -and ($j + 3 -eq $words.Count)) {
                        $isModel = $true; break
                    }
                }
            }
        }
    }
    if ($isModel) {
        return [pscustomobject]@{ Category = 'model_query'; IsModelQuery = $true; Score = 1.0; MatchedKeywords = @('model') }
    }

    $wordSet = [System.Collections.Generic.HashSet[string]]::new($words, [System.StringComparer]::OrdinalIgnoreCase)
    $bestCat = 'general'
    $bestHits = [System.Collections.Generic.List[string]]::new()
    foreach ($cat in $script:IntentCategories) {
        $hits = [System.Collections.Generic.List[string]]::new()
        foreach ($kw in $cat.Words) {
            if ($wordSet.Contains($kw)) { $hits.Add($kw) }
        }
        if ($hits.Count -gt $bestHits.Count) {
            $bestCat = $cat.Name
            $bestHits = $hits
        }
    }
    if ($bestHits.Count -eq 0) {
        return [pscustomobject]@{ Category = 'general'; IsModelQuery = $false; Score = 0.0; MatchedKeywords = @() }
    }
    $scoreMilli = [Math]::Min(1000, [int][Math]::Floor(($bestHits.Count * 1000) / $words.Count))
    return [pscustomobject]@{
        Category        = $bestCat
        IsModelQuery    = $false
        Score           = [Math]::Round($scoreMilli / 1000.0, 3)
        MatchedKeywords = $bestHits.ToArray()
    }
}

function Get-NaturalLanguageIntent {
    param(
        [Parameter(Mandatory = $false, Position = 0)]
        [AllowEmptyString()]
        [string[]]$Query = @('')
    )

    if ($null -eq $Query -or $Query.Count -eq 0) {
        return Get-PurePsIntentSingle -SingleQuery ''
    }

    if ($Query.Count -eq 1) {
        $single = if ($null -eq $Query[0]) { '' } else { $Query[0] }
        if (Test-NTAIRustActive) {
            return ConvertFrom-IntentWire -Raw ([NewTerminalAI.RustNativeBridge]::DetectIntent($single))
        }
        return Get-PurePsIntentSingle -SingleQuery $single
    }

    if (Test-NTAIRustActive) {
        $joined = [string]::Join("`0", $Query)
        $rawOut = [NewTerminalAI.RustNativeBridge]::DetectIntentBatch($joined)
        $parts = $rawOut.Split([char]0)
        $out = [System.Collections.Generic.List[object]]::new($Query.Count)
        for ($i = 0; $i -lt $Query.Count; $i++) {
            $wire = if ($i -lt $parts.Length) { $parts[$i] } else { 'general|0|0|' }
            $out.Add((ConvertFrom-IntentWire -Raw $wire))
        }
        return $out.ToArray()
    }

    $out = [System.Collections.Generic.List[object]]::new($Query.Count)
    foreach ($q in $Query) {
        $out.Add((Get-PurePsIntentSingle -SingleQuery $(if ($null -eq $q) { '' } else { $q })))
    }
    return $out.ToArray()
}
#endregion Intent Detection & Clean Command Extraction

function Write-AIResponse {
    param(
        [string]$Message,
        [string]$Type = "info"
    )

    $colors = @{
        "success" = "Green"
        "error" = "Red"
        "warning" = "Yellow"
        "info" = "Cyan"
        "command" = "White"
    }

    $color = $colors[$Type.ToLower()]
    if (-not $color) { $color = "White" }

    $prefix = switch ($Type.ToLower()) {
        "success" { "[SUCCESS $(Get-Date -Format 'HH:mm:ss')]" }
        "error" { "[ERROR $(Get-Date -Format 'HH:mm:ss')]" }
        "warning" { "[WARN $(Get-Date -Format 'HH:mm:ss')]" }
        "info" { "[INFO $(Get-Date -Format 'HH:mm:ss')]" }
        "command" { "[COMMAND $(Get-Date -Format 'HH:mm:ss')]" }
        default { "[$(Get-Date -Format 'HH:mm:ss')]" }
    }

    Write-Host "$prefix $Message" -ForegroundColor $color
}

function Test-OllamaBaseUrl {
    param([string]$BaseUrl)
    if ([string]::IsNullOrWhiteSpace($BaseUrl)) { return $false }
    $uri = $null
    if (-not [System.Uri]::TryCreate($BaseUrl, [System.UriKind]::Absolute, [ref]$uri)) {
        return $false
    }
    return ($uri.Scheme -eq 'http' -or $uri.Scheme -eq 'https')
}

function Test-OllamaConnection {
    if (-not (Test-OllamaBaseUrl -BaseUrl $script:OllamaBaseUrl)) {
        return $false
    }
    try {
        Invoke-RestMethod -Uri "$script:OllamaBaseUrl/api/tags" -Method Get -TimeoutSec $script:OllamaConnectTimeoutSec -ErrorAction Stop | Out-Null
        return $true
    }
    catch {
        return $false
    }
}

function Invoke-OllamaAPI {
    param(
        [string]$Prompt,
        [string]$SystemPrompt = "",
        [string]$Model = $script:OllamaModel
    )

    if (-not (Test-OllamaBaseUrl -BaseUrl $script:OllamaBaseUrl)) {
        throw "Invalid Ollama URL configured (must use http:// or https://)"
    }

    $body = @{
        model = $Model
        prompt = $Prompt
        system = $SystemPrompt
        stream = $false
        options = @{
            temperature = 0.1
            top_p = 0.9
            num_predict = 1000
        }
    } | ConvertTo-Json -Depth 3

    try {
        # The explicit charset matters on Windows PowerShell 5.1, which otherwise sends a string body as
        # ISO-8859-1 and garbles any non-ASCII character in the request.
        $response = Invoke-RestMethod -Uri "$script:OllamaBaseUrl/api/generate" -Method Post -Body $body -ContentType "application/json; charset=utf-8" -TimeoutSec $script:OllamaTimeoutSec -ErrorAction Stop
        if ($null -eq $response -or $null -eq $response.response) {
            return ""
        }
        return [string]$response.response
    }
    catch {
        $safeMsg = Protect-SensitiveText -Text $_.Exception.Message
        throw "Ollama API call failed: $safeMsg"
    }
}

function Show-ThinkingAnimation {
    param(
        [string]$Message = "Thinking",
        [int]$DurationMs = 2000
    )

    $frames = @("[*]", "[+]", "[x]", "[+]")
    $startTime = Get-Date
    $frameIndex = 0

    while ((Get-Date) - $startTime -lt [TimeSpan]::FromMilliseconds($DurationMs)) {
        Write-Host "`r$($frames[$frameIndex]) $Message..." -NoNewline -ForegroundColor Yellow
        Start-Sleep -Milliseconds 200
        $frameIndex = ($frameIndex + 1) % $frames.Length
    }

    Write-Host "`r" -NoNewline
    Write-Host (" " * ($Message.Length + 20)) -NoNewline
    Write-Host "`r" -NoNewline
}

function Get-ContextInfo {
    $currentPath = Get-Location
    $pathType = "General Directory"
    $gitBranch = $null
    $gitStatus = $null

    if (Test-Path ".git") {
        $pathType = "Git Repository"
        try {
            # 'git branch --show-current' prints nothing on a detached HEAD, so the result can be $null.
            $branchOutput = git branch --show-current 2>$null
            $gitBranch = if ($branchOutput) { "$branchOutput".Trim() } else { $null }
            if (-not $gitBranch) {
                $shortHash = git rev-parse --short HEAD 2>$null
                $gitBranch = if ($shortHash) { "detached@$("$shortHash".Trim())" } else { "unknown" }
            }
            $gitStatusOutput = git status --porcelain 2>$null
            $gitStatus = if ($gitStatusOutput) { "Modified files present" } else { "Clean" }
        }
        catch {
            $gitBranch = "unknown"
            $gitStatus = "unknown"
        }
    }
    elseif (Test-Path "package.json") {
        $pathType = "Node.js Project"
    }
    elseif ((Test-Path "*.sln") -or (Test-Path "*.csproj")) {
        $pathType = ".NET Project"
    }
    elseif ((Test-Path "requirements.txt") -or (Test-Path "*.py")) {
        $pathType = "Python Project"
    }
    elseif (Test-Path "Cargo.toml") {
        $pathType = "Rust Project"
    }
    elseif (Test-Path "go.mod") {
        $pathType = "Go Project"
    }

    return @{
        Path = $currentPath.Path
        PathType = $pathType
        GitBranch = $gitBranch
        GitStatus = $gitStatus
    }
}

function Get-CommandSuggestion {
    param(
        [string]$NaturalLanguage
    )

    $context = Get-ContextInfo

    # Answer questions about the AI model locally. Hardware questions go to the LLM.
    $intent = Get-NaturalLanguageIntent -Query $NaturalLanguage
    if ($intent.IsModelQuery) {
        return "Write-Host 'Current AI Model: $script:OllamaModel' -ForegroundColor Green"
    }

    $systemPrompt = @"
You are a PowerShell command generator. Convert natural language requests into PowerShell commands.

CRITICAL: Return ONLY the PowerShell command. No explanations, no markdown, no code blocks, no additional text.

Rules:
1. Generate ONLY the PowerShell command, nothing else
2. NO markdown formatting (no ```, no code blocks)
3. NO explanations or descriptions
4. Use simple, direct PowerShell cmdlets when possible
5. For common tasks, prefer these patterns:
   - Date/time: Get-Date
   - File listing: Get-ChildItem or ls
   - Disk space: Get-PSDrive -PSProvider FileSystem | Select-Object Name,Used,Free,@{Name='Size(GB)';Expression={[math]::Round((`$_.Used+`$_.Free)/1GB,2)}},@{Name='FreeSpace(GB)';Expression={[math]::Round(`$_.Free/1GB,2)}}
   - Disk usage simple: Get-PSDrive -PSProvider FileSystem
   - Processes: Get-Process
   - Services: Get-Service
   - System info: Get-ComputerInfo
   - Network info: Get-NetIPAddress
   - Current user: whoami
   - System uptime: (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
   - Create file: New-Item -ItemType File -Name "filename.ext"
   - Create empty file: New-Item -ItemType File -Path "filename.ext"
   - Create file with content: New-Item -ItemType File -Path "filename.ext" -Value "content"
   - Append to file: Add-Content -Path "filename.ext" -Value "content"
   - Overwrite a file: Set-Content -Path "filename.ext" -Value "content"
   - Find/search file: Get-ChildItem -Name "filename*" -Recurse
   - Check if file exists: Test-Path "filename.ext"
   - Read file content: Get-Content "filename.ext"
   - Delete file: Remove-Item "filename.ext"
   - Copy file: Copy-Item "source.ext" "destination.ext"
   - Move/rename file: Move-Item "old.ext" "new.ext"
6. Avoid complex WMI queries unless specifically needed
7. Use PowerShell 5+ compatible syntax
8. Generate complete, working commands
9. For disk space, always show human-readable format
10. For file operations, always use appropriate cmdlets (New-Item, Get-ChildItem, Test-Path, etc.)
11. Never add -Force, -Recurse or -Confirm:`$false unless the user explicitly asked for it

System Context:
OS: $($script:SystemInfo.OS)
Current Directory: $($context.Path)
Directory Type: $($context.PathType)

Examples:
Input: "show disk space"
Output: Get-PSDrive -PSProvider FileSystem

Input: "create a file named test.txt"
Output: New-Item -ItemType File -Name "test.txt"

Input: "find file test.txt"
Output: Get-ChildItem -Name "test.txt" -Recurse

Input: "list all files"
Output: Get-ChildItem
"@

    if ($context.GitBranch) {
        $systemPrompt += "`nGit Branch: $($context.GitBranch) ($($context.GitStatus))"
    }

    try {
        $response = Invoke-OllamaAPI -Prompt $NaturalLanguage -SystemPrompt $systemPrompt
        if ($null -eq $response) { return "" }
        return $response.Trim()
    }
    catch {
        throw "Failed to generate command: $($_.Exception.Message)"
    }
}

function ConvertTo-CleanCommand {
    # Reduces a model response to the command it contains.
    # - If the reply has a Markdown fenced block, the command is the body of the first block and any
    #   prose around it is dropped (otherwise "Here is the command:" would be executed too).
    # - A reply wrapped in inline backticks (`Get-Date`) is unwrapped.
    param([string]$Response)

    if (-not $Response) { return "" }

    if (Test-NTAIRustActive) {
        return [NewTerminalAI.RustNativeBridge]::CleanCommand($Response)
    }

    $text = ($Response -replace "`r`n", "`n").Trim()

    $fenced = $script:RxFencedBlock.Match($text)
    if ($fenced.Success) {
        return $fenced.Groups[1].Value.Trim()
    }

    $inline = $script:RxInlineTicks.Match($text)
    if ($inline.Success) {
        return $inline.Groups[1].Value.Trim()
    }

    $kept = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $text.Split("`n")) {
        if (-not $script:RxBareFenceLine.IsMatch($line.Trim())) {
            $kept.Add($line)
        }
    }
    return ([string]::Join("`n", $kept)).Trim()
}

#region Safety gate
# ---------------------------------------------------------------------------------------------
# The gate decides whether a generated command may run without an explicit confirmation.
#
# It parses the command with the PowerShell parser and walks the whole syntax tree, so aliases,
# abbreviated parameters, backtick escapes, comments, statement chains, nested script blocks and
# subexpressions are all seen the way PowerShell will execute them. It fails closed: anything that
# cannot be parsed or analysed is flagged.
#
# The tables below are static on purpose. The verdict must not depend on the aliases, PATH or files
# of the machine it runs on, so it is the same on Windows, Linux and macOS.
#
# This is a review gate, not a sandbox. It does not inspect what a script, executable or
# user-defined function does when it is run by name.
# ---------------------------------------------------------------------------------------------

$script:GateAlias = @{
    'ri' = 'remove-item'; 'rm' = 'remove-item'; 'rmdir' = 'remove-item'; 'rd' = 'remove-item'; 'del' = 'remove-item'; 'erase' = 'remove-item'
    'rp' = 'remove-itemproperty'; 'clc' = 'clear-content'; 'cli' = 'clear-item'; 'clp' = 'clear-itemproperty'
    'iex' = 'invoke-expression'; 'icm' = 'invoke-command'; 'saps' = 'start-process'; 'start' = 'start-process'
    'sc' = 'set-content'; 'mi' = 'move-item'; 'mv' = 'move-item'; 'move' = 'move-item'
    'ci' = 'copy-item'; 'cp' = 'copy-item'; 'copy' = 'copy-item'; 'cpi' = 'copy-item'; 'ni' = 'new-item'
    'si' = 'set-item'; 'sp' = 'set-itemproperty'; 'rni' = 'rename-item'; 'ren' = 'rename-item'
    '%' = 'foreach-object'; 'foreach' = 'foreach-object'; 'tee' = 'tee-object'
    'kill' = 'stop-process'; 'spps' = 'stop-process'; 'spsv' = 'stop-service'; 'epcsv' = 'export-csv'
    'sal' = 'set-alias'; 'nal' = 'new-alias'; 'ipal' = 'import-alias'
    'iwr' = 'invoke-webrequest'; 'irm' = 'invoke-restmethod'
    'r' = 'invoke-history'; 'ihy' = 'invoke-history'; 'ii' = 'invoke-item'
}

$script:GateDestructiveVerb = @{
    'remove'    = 'deletes something'
    'clear'     = 'erases content'
    'format'    = 'formats a volume'
    'uninstall' = 'uninstalls software'
    'reset'     = 'resets state'
    'stop'      = 'stops a process, a service or the computer'
    'restart'   = 'restarts a service or the computer'
}

$script:GateVerbExempt = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'clear-host', 'clear-variable', 'clear-history', 'remove-variable', 'remove-module', 'remove-job',
    'remove-event', 'remove-typedata', 'remove-psbreakpoint', 'remove-pssession',
    'format-table', 'format-list', 'format-wide', 'format-custom', 'format-hex',
    'stop-job', 'stop-transcript'
), [System.StringComparer]::OrdinalIgnoreCase)

$script:GateFlaggedCmdlet = @{
    'invoke-expression'              = 'executes a string as code'
    'invoke-command'                 = 'executes a script block or file locally or remotely'
    'add-type'                       = 'compiles and loads code'
    'invoke-history'                 = 're-runs an earlier command'
    'invoke-item'                    = 'opens a file with its default handler, which runs executables and scripts'
    'set-alias'                      = 'redefines a command name'
    'new-alias'                      = 'redefines a command name'
    'import-alias'                   = 'redefines command names'
    'invoke-cimmethod'               = 'calls a CIM/WMI method'
    'invoke-wmimethod'               = 'calls a CIM/WMI method'
    'set-content'                    = 'overwrites a file'
    'out-file'                       = 'overwrites a file'
    'export-csv'                     = 'overwrites a file'
    'export-clixml'                  = 'overwrites a file'
    'set-item'                       = 'overwrites a file, variable or provider item'
    'set-executionpolicy'            = 'changes the PowerShell script execution policy'
    'start-bitstransfer'             = 'downloads or uploads files and can overwrite existing files'
    'set-acl'                        = 'modifies file or registry access permissions'
    'set-mppreference'               = 'changes Windows Defender security settings'
    'add-mppreference'               = 'changes Windows Defender security exclusions'
    'enable-psremoting'              = 'enables remote PowerShell execution'
    'disable-bitlocker'              = 'disables disk encryption'
    'disable-localuser'              = 'disables a local user account'
    'disable-scheduledtask'          = 'disables a scheduled task'
    'disable-windowsoptionalfeature' = 'disables a Windows system feature'
    'register-objectevent'           = 'registers an event handler that runs code asynchronously'
    'register-cimindicationevent'    = 'registers an event handler that runs code asynchronously'
    'register-wmievent'              = 'registers an event handler that runs code asynchronously'
    'initialize-disk'                = 're-initialises a disk'
    'initialize-volume'              = 're-initialises a volume'
    'set-partition'                  = 'changes a partition'
    'resize-partition'               = 'changes a partition'
    'set-disk'                       = 'changes a disk'
    'restore-computer'               = 'rolls the system back to a restore point'
    'unregister-scheduledtask'       = 'deletes a scheduled task'
    'start-transcript'               = 'overwrites a file'
    'register-scheduledtask'         = 'schedules a command to run later, where the gate cannot check it'
    'register-scheduledjob'          = 'schedules a command to run later, where the gate cannot check it'
    'new-service'                    = 'installs a service that runs a command the gate cannot check'
}

$script:GateKnownVerb = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'add', 'approve', 'assert', 'backup', 'block', 'build', 'checkpoint', 'clear', 'close', 'compare', 'complete',
    'compress', 'confirm', 'connect', 'convert', 'convertfrom', 'convertto', 'copy', 'debug', 'deny', 'deploy',
    'disable', 'disconnect', 'dismount', 'edit', 'enable', 'enter', 'exit', 'expand', 'export', 'find', 'format',
    'get', 'grant', 'group', 'hide', 'import', 'initialize', 'install', 'invoke', 'join', 'limit', 'lock', 'measure',
    'merge', 'mount', 'move', 'new', 'open', 'optimize', 'out', 'ping', 'pop', 'protect', 'publish', 'push', 'read',
    'receive', 'redo', 'register', 'remove', 'rename', 'repair', 'request', 'reset', 'resize', 'resolve', 'restart',
    'restore', 'resume', 'revoke', 'save', 'search', 'select', 'send', 'set', 'show', 'skip', 'split', 'start', 'step',
    'stop', 'submit', 'suspend', 'switch', 'sync', 'test', 'trace', 'unblock', 'undo', 'uninstall', 'unlock',
    'unprotect', 'unpublish', 'unregister', 'update', 'use', 'wait', 'watch', 'write',
    'foreach', 'where', 'sort', 'tee'
), [System.StringComparer]::OrdinalIgnoreCase)

$script:GateReadOnlyVerb = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'get', 'test', 'select', 'where', 'sort', 'group', 'format', 'measure', 'find', 'show', 'resolve',
    'import', 'write', 'read', 'convertto', 'convertfrom', 'join', 'split', 'compare', 'foreach', 'search'
), [System.StringComparer]::OrdinalIgnoreCase)

$script:GateNativeAlways = @{}
foreach ($name in 'sudo', 'doas', 'su', 'runas', 'gsudo', 'pkexec') { $script:GateNativeAlways[$name] = 'runs a command with elevated rights' }
$script:GateShell = [System.Collections.Generic.HashSet[string]]::new([string[]]@('powershell', 'pwsh', 'cmd', 'bash', 'sh', 'zsh', 'dash', 'ksh', 'csh', 'tcsh', 'fish', 'wsl', 'ssh'), [System.StringComparer]::OrdinalIgnoreCase)
foreach ($name in $script:GateShell) { $script:GateNativeAlways[$name] = 'starts a nested shell the gate cannot inspect' }
foreach ($name in 'mshta', 'wscript', 'cscript', 'rundll32', 'regsvr32', 'wmic', 'forfiles', 'schtasks', 'at', 'crontab') { $script:GateNativeAlways[$name] = 'launches code the gate cannot inspect' }
foreach ($name in 'unlink', 'shred', 'srm', 'sdelete', 'wipe', 'truncate') { $script:GateNativeAlways[$name] = 'deletes or truncates files' }
foreach ($name in 'format', 'diskpart', 'fdisk', 'sfdisk', 'gdisk', 'parted', 'wipefs', 'dd', 'mkswap', 'cipher', 'fsutil', 'bcdedit', 'vssadmin', 'wbadmin') { $script:GateNativeAlways[$name] = 'modifies disks or volumes' }
foreach ($name in 'shutdown', 'reboot', 'poweroff', 'halt', 'logoff', 'init', 'telinit') { $script:GateNativeAlways[$name] = 'shuts down or restarts the system' }
foreach ($name in 'pkill', 'killall', 'taskkill', 'tskill') { $script:GateNativeAlways[$name] = 'kills processes' }
foreach ($name in 'regedit') { $script:GateNativeAlways[$name] = 'modifies the registry' }

$script:GateInterpreter = @{
    'python' = 'c'; 'python2' = 'c'; 'python3' = 'c'; 'py' = 'c'; 'perl' = 'eE'; 'ruby' = 'e'
    'node' = 'ep'; 'nodejs' = 'ep'; 'bun' = 'ep'; 'deno' = ''; 'php' = 'r'; 'lua' = 'e'; 'osascript' = 'e'
}

$script:GateWrapper = [System.Collections.Generic.HashSet[string]]::new([string[]]@('env', 'nohup', 'nice', 'ionice', 'time', 'command', 'exec', 'xargs', 'stdbuf', 'timeout', 'watch', 'busybox', 'setsid'), [System.StringComparer]::OrdinalIgnoreCase)

$script:GateSafeSubcommand = @{
    'reg'       = [System.Collections.Generic.HashSet[string]]::new([string[]]@('query', 'compare'), [System.StringComparer]::OrdinalIgnoreCase)
    'systemctl' = [System.Collections.Generic.HashSet[string]]::new([string[]]@('status', 'list-units', 'list-unit-files', 'list-timers', 'list-sockets', 'list-jobs', 'list-dependencies', 'is-active', 'is-enabled', 'is-failed', 'show', 'cat', 'get-default', 'help'), [System.StringComparer]::OrdinalIgnoreCase)
    'diskutil'  = [System.Collections.Generic.HashSet[string]]::new([string[]]@('list', 'info'), [System.StringComparer]::OrdinalIgnoreCase)
    'launchctl' = [System.Collections.Generic.HashSet[string]]::new([string[]]@('list', 'print'), [System.StringComparer]::OrdinalIgnoreCase)
}

$script:GateReadOnlyNative = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'grep', 'egrep', 'fgrep', 'rg', 'ag', 'ack', 'findstr', 'cat', 'type', 'more', 'less', 'head', 'tail', 'wc', 'sort',
    'uniq', 'cut', 'tr', 'echo', 'printf', 'man', 'which', 'where', 'whereis', 'whoami', 'hostname', 'date', 'ls', 'dir',
    'tree', 'ps', 'top', 'df', 'du', 'free', 'uname', 'ping', 'tracert', 'traceroute', 'nslookup', 'dig', 'ipconfig',
    'ifconfig', 'netstat', 'lsblk', 'id'
), [System.StringComparer]::OrdinalIgnoreCase)

$script:GateSafeType = @{}
foreach ($name in 'math', 'string', 'char', 'int', 'int16', 'int32', 'int64', 'long', 'uint32', 'uint64', 'double', 'single', 'float',
    'decimal', 'bool', 'boolean', 'byte', 'bigint', 'numerics.biginteger', 'datetime', 'datetimeoffset', 'timespan', 'timezoneinfo',
    'guid', 'version', 'semver', 'convert', 'bitconverter', 'array', 'enum', 'uri', 'regex', 'text.regularexpressions.regex',
    'text.encoding', 'text.stringbuilder', 'io.path', 'console', 'ipaddress', 'net.ipaddress', 'net.dns', 'net.webutility',
    'web.httputility', 'cultureinfo', 'globalization.cultureinfo', 'runtime.interopservices.runtimeinformation',
    'pscustomobject', 'psobject', 'hashtable', 'ordered', 'object', 'random', 'collections.arraylist',
    'collections.generic.list', 'collections.generic.dictionary', 'collections.generic.hashset', 'linq.enumerable',
    'diagnostics.stopwatch', 'net.networkinformation.networkinterface', 'net.networkinformation.ipglobalproperties') {
    $script:GateSafeType[$name] = '.'
}
$script:GateSafeType['environment'] = '^(NewLine|MachineName|UserName|UserDomainName|OSVersion|ProcessorCount|Is64Bit\w+|GetEnvironmentVariables?|ExpandEnvironmentVariables|GetFolderPath|CurrentDirectory|TickCount(64)?|Version|SystemDirectory|GetLogicalDrives|ProcessId|ProcessPath|CommandLine|GetCommandLineArgs|UserInteractive|WorkingSet|SystemPageSize)$'
$script:GateSafeType['io.file'] = '^(Exists|ReadAll(Text|Lines|Bytes)|ReadLines|GetAttributes|Get(LastWrite|LastAccess|Creation)Time(Utc)?)$'
$script:GateSafeType['io.directory'] = '^(Exists|GetFiles|GetDirectories|GetFileSystemEntries|Enumerate\w+|GetCurrentDirectory|GetParent|GetLogicalDrives|GetDirectoryRoot|Get(LastWrite|LastAccess|Creation)Time(Utc)?)$'
$script:GateSafeType['io.driveinfo'] = '^GetDrives$'
$script:GateSafeType['security.principal.windowsidentity'] = '^GetCurrent$'

$script:GateAstNamespace = 'System.Management.Automation.Language.'

function ConvertTo-GateToken {
    param($Element)

    $ns = $script:GateAstNamespace
    $typeName = $Element.GetType().FullName

    if ($typeName -eq "${ns}CommandParameterAst") {
        $argumentText = $null
        if ($Element.Argument) { $argumentText = $Element.Argument.Extent.Text }
        return [pscustomobject]@{ Kind = 'param'; Text = ('-' + $Element.ParameterName); Flag = $Element.ParameterName.ToLowerInvariant(); Arg = $argumentText }
    }
    if ($typeName -eq "${ns}StringConstantExpressionAst") {
        $value = [string]$Element.Value
        $flag = $null
        $m = $script:RxUnicodeDashFlag.Match($value)
        if ($m.Success) { $flag = $m.Groups[1].Value.ToLowerInvariant() }
        return [pscustomobject]@{ Kind = 'const'; Text = $value; Flag = $flag; Arg = $null }
    }
    if ($typeName -eq "${ns}VariableExpressionAst" -and $Element.VariablePath.UserPath -eq 'null') {
        return [pscustomobject]@{ Kind = 'null'; Text = '$null'; Flag = $null; Arg = $null }
    }
    if ($typeName -eq "${ns}ScriptBlockExpressionAst") {
        return [pscustomobject]@{ Kind = 'block'; Text = '{}'; Flag = $null; Arg = $null }
    }
    if ($typeName -eq "${ns}ConstantExpressionAst") {
        return [pscustomobject]@{ Kind = 'const'; Text = [string]$Element.Value; Flag = $null; Arg = $null }
    }
    if ($typeName -eq "${ns}ArrayLiteralAst") {
        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $Element.Elements) {
            foreach ($sub in @(ConvertTo-GateToken -Element $item)) {
                $items.Add($sub)
            }
        }
        return $items.ToArray()
    }
    return [pscustomobject]@{ Kind = 'dyn'; Text = '<dynamic>'; Flag = $null; Arg = $null }
}

function ConvertTo-GateTextToken {
    param([string]$Text)

    $flag = $null
    $m = $script:RxAsciiDashFlag.Match($Text)
    if ($m.Success) { $flag = $m.Groups[1].Value.ToLowerInvariant() }
    return [pscustomobject]@{ Kind = 'const'; Text = $Text; Flag = $flag; Arg = $null }
}

function Test-GateFlag {
    param($Tokens, [string]$Full, [int]$Min = 1)

    foreach ($token in $Tokens) {
        if (-not $token.Flag) { continue }
        $flagName = ($token.Flag -split '[:=]')[0]
        if ($flagName.Length -ge $Min -and $Full.StartsWith($flagName)) { return $true }
    }
    return $false
}

function Get-GateFlagValue {
    param($Tokens, [string]$Full, [int]$Min = 1)

    for ($i = 0; $i -lt $Tokens.Count; $i++) {
        $token = $Tokens[$i]
        if ($token.Kind -ne 'param' -or $token.Flag.Length -lt $Min -or -not $Full.StartsWith($token.Flag)) { continue }
        if ($token.Arg) { return $token.Arg.Trim('"', "'") }
        if ($i + 1 -lt $Tokens.Count) { return $Tokens[$i + 1].Text }
    }
    return $null
}

function Test-GitLongOption {
    param([string[]]$Word, [string[]]$Name)

    foreach ($current in $Word) {
        if (-not $current.StartsWith('--') -or $current.Length -lt 4) { continue }
        $option = ($current.Substring(2) -split '=')[0].ToLowerInvariant()
        if ($option.Length -lt 2) { continue }
        foreach ($candidate in $Name) {
            if ($candidate.StartsWith($option)) { return $true }
        }
    }
    return $false
}

function Get-GitCommandRisk {
    param([string[]]$Word, [bool]$HasDynamic)

    if ($HasDynamic) { return 'git is called with arguments that are only known at run time' }

    $i = 0
    while ($i -lt $Word.Count) {
        $current = $Word[$i]
        if ($current -cin '-c', '--config-env', '--exec-path' -or
            $current -like '--exec-path=*' -or
            $current -like '--config-env=*' -or
            ($current.StartsWith('-c', [System.StringComparison]::Ordinal) -and $current.Length -gt 2)) {
            return 'git -c / --exec-path can redefine what git runs'
        }
        if ($current -cin '-C', '--git-dir', '--work-tree', '--namespace') { $i += 2; continue }
        if ($current.StartsWith('-')) { $i++; continue }
        break
    }
    if ($i -ge $Word.Count) { return $null }

    $sub = $Word[$i].ToLowerInvariant()
    $rest = @()
    if ($i + 1 -lt $Word.Count) { $rest = @($Word[($i + 1)..($Word.Count - 1)]) }
    $restLower = [System.Collections.Generic.List[string]]::new($rest.Count)
    $shortBuilder = [System.Text.StringBuilder]::new()
    $positional = [System.Collections.Generic.List[string]]::new()
    foreach ($w in $rest) {
        $restLower.Add($w.ToLowerInvariant())
        if ($script:RxShortLetters.IsMatch($w)) {
            [void]$shortBuilder.Append($w.Substring(1))
        }
        if (-not $w.StartsWith('-')) {
            $positional.Add($w)
        }
    }
    $short = $shortBuilder.ToString()

    switch ($sub) {
        'reset' { if (Test-GitLongOption -Word $rest -Name 'hard', 'merge', 'keep') { return 'git reset --hard discards local work' } }
        'clean' { if ($short -cnotmatch 'n' -and -not (Test-GitLongOption -Word $rest -Name 'dry-run')) { return 'git clean deletes untracked files' } }
        'checkout' {
            if ($rest -contains '--' -or $rest -contains '.' -or $short -cmatch 'f' -or (Test-GitLongOption -Word $rest -Name 'force')) {
                return 'git checkout discards local changes'
            }
            $createsBranch = $short -cmatch '[bBt]' -or (Test-GitLongOption -Word $rest -Name 'orphan', 'track')
            if ($positional.Count -ge 2 -and -not $createsBranch) { return 'git checkout overwrites files with another version' }
        }
        'switch' { if ($short -cmatch '[fC]' -or (Test-GitLongOption -Word $rest -Name 'force', 'discard-changes', 'force-create')) { return 'git switch discards local changes' } }
        'restore' {
            $staged = $short -cmatch 'S' -or (Test-GitLongOption -Word $rest -Name 'staged')
            $worktree = $short -cmatch 'W' -or (Test-GitLongOption -Word $rest -Name 'worktree')
            if (-not $staged -or $worktree) { return 'git restore discards local changes' }
        }
        'push' {
            if (Test-GitLongOption -Word $rest -Name 'receive-pack', 'exec') {
                return 'git push --receive-pack / --exec runs an arbitrary command'
            }
            $hasRefspec = $false
            foreach ($rw in $rest) {
                if ($script:RxForceRefspec.IsMatch($rw)) { $hasRefspec = $true; break }
            }
            if ($short -cmatch '[fd]' -or (Test-GitLongOption -Word $rest -Name 'force', 'force-with-lease', 'force-if-includes', 'delete', 'mirror', 'prune') -or $hasRefspec) {
                return 'git push rewrites or deletes remote refs'
            }
        }
        'branch' {
            $delete = $short -cmatch 'd' -or (Test-GitLongOption -Word $rest -Name 'delete')
            $force = $short -cmatch 'f' -or (Test-GitLongOption -Word $rest -Name 'force')
            if ($short -cmatch 'D' -or ($delete -and $force)) { return 'git branch -D force-deletes a branch' }
        }
        'stash' { if ($restLower -contains 'drop' -or $restLower -contains 'clear') { return 'git stash drop/clear deletes stashed work' } }
        'rm' { if (-not (Test-GitLongOption -Word $rest -Name 'cached')) { return 'git rm deletes files' } }
        'reflog' { if ($restLower -contains 'expire' -or $restLower -contains 'delete') { return 'git reflog expire/delete removes recovery data' } }
        'gc' { if (Test-GitLongOption -Word $rest -Name 'prune') { return 'git gc --prune removes recovery data' } }
        'worktree' { if ($restLower -contains 'remove' -or $restLower -contains 'prune') { return 'git worktree remove deletes a working tree' } }
        'bisect' { if ($positional.Count -and $positional[0].ToLowerInvariant() -eq 'run') { return 'git bisect run executes an arbitrary command' } }
        'rebase' { if ($short -cmatch '[xe]' -or (Test-GitLongOption -Word $rest -Name 'exec', 'command')) { return 'git rebase --exec runs an arbitrary command' } }
        'submodule' {
            if ($restLower -contains 'deinit') { return 'git submodule deinit removes submodule work trees' }
            if ($restLower -contains 'foreach') { return 'git submodule foreach runs an arbitrary command' }
        }
        'difftool' { if ($short -cmatch '[xe]' -or (Test-GitLongOption -Word $rest -Name 'extcmd', 'command')) { return 'git difftool --extcmd runs an arbitrary command' } }
        'mergetool' { if ($short -cmatch 't' -or (Test-GitLongOption -Word $rest -Name 'tool')) { return 'git mergetool can invoke an arbitrary command' } }
        { $_ -in 'clone', 'fetch', 'pull', 'ls-remote' } {
            if (Test-GitLongOption -Word $rest -Name 'upload-pack') { return 'git --upload-pack runs an arbitrary command' }
        }
        'archive' { if (Test-GitLongOption -Word $rest -Name 'exec') { return 'git archive --exec runs an arbitrary command' } }
        'update-ref' { if ($rest -ccontains '-d') { return 'git update-ref -d deletes a ref' } }
        'config' {
            foreach ($rl in $restLower) {
                if ($script:RxGitDangerConfig.IsMatch($rl)) { return 'git config alias can make git run arbitrary commands' }
            }
        }
        { $_ -in 'filter-branch', 'filter-repo' } { return "git $sub rewrites history" }
    }
    return $null
}

function ConvertTo-EncodedGateToken {
    param($Tokens)
    if (-not $Tokens -or $Tokens.Count -eq 0) { return '' }
    $sb = [System.Text.StringBuilder]::new($Tokens.Count * 16)
    $first = $true
    foreach ($t in $Tokens) {
        if (-not $t) { continue }
        if (-not $first) { [void]$sb.Append([char]0x1E) }
        $first = $false
        $kind = if ($t.Kind) { [string]$t.Kind } else { 'dyn' }
        $text = if ($null -ne $t.Text) { ([string]$t.Text).Replace([char]0x1E, ' ').Replace([char]0x1F, ' ') } else { '' }
        $flag = if ($t.Flag) { ([string]$t.Flag).Replace([char]0x1E, ' ').Replace([char]0x1F, ' ') } else { '' }
        $arg = if ($t.Arg) { ([string]$t.Arg).Replace([char]0x1E, ' ').Replace([char]0x1F, ' ') } else { '' }
        [void]$sb.Append($kind).Append([char]0x1F).Append($text).Append([char]0x1F).Append($flag).Append([char]0x1F).Append($arg)
    }
    return $sb.ToString()
}

function Get-NamedCommandRisk {
    # Returns the reason a command (name plus argument tokens) is flagged, or $null when no rule matches.
    param(
        [string]$Name,
        $Tokens,
        [bool]$Piped = $false,
        [int]$Depth = 0
    )

    $tokenList = [System.Collections.Generic.List[object]]::new()
    if ($Tokens) {
        foreach ($tok in $Tokens) {
            if ($tok) { $tokenList.Add($tok) }
        }
    }

    if (Test-NTAIRustActive) {
        $encoded = ConvertTo-EncodedGateToken -Tokens $tokenList
        return [NewTerminalAI.RustNativeBridge]::ClassifyNamedCommand($Name, $encoded, $Piped, [uint32]$Depth)
    }

    if ($Depth -gt 6) { return 'commands are nested too deeply to analyse' }

    # "Module\Remove-Item", "/bin/rm" and "C:\Windows\System32\cmd.exe" all reduce to the bare name.
    $n = $script:RxExeExt.Replace(($Name -split '[\\/]')[-1].ToLowerInvariant(), '')
    if (-not $n) { return $null }
    if ($script:GateAlias.ContainsKey($n)) { $n = $script:GateAlias[$n] }

    $consts = [System.Collections.Generic.List[string]]::new()
    $words = [System.Collections.Generic.List[string]]::new()
    $lower = [System.Collections.Generic.List[string]]::new()
    $hasDynamic = $false
    $hasBlock = $false
    foreach ($t in $tokenList) {
        if ($t.Kind -eq 'const') {
            $consts.Add($t.Text)
            $words.Add($t.Text)
            $lower.Add($t.Text.ToLowerInvariant())
        } elseif ($t.Kind -eq 'param') {
            $words.Add($t.Text)
            $lower.Add($t.Text.ToLowerInvariant())
        } elseif ($t.Kind -eq 'dyn') {
            $hasDynamic = $true
        } elseif ($t.Kind -eq 'block') {
            $hasBlock = $true
        }
    }

    # ---- PowerShell cmdlets -------------------------------------------------------------------
    if ($script:GateFlaggedCmdlet.ContainsKey($n)) { return "$n $($script:GateFlaggedCmdlet[$n])" }

    $cmdMatch = $script:RxCmdletShape.Match($n)
    if ($cmdMatch.Success -and $script:GateKnownVerb.Contains($cmdMatch.Groups[1].Value)) {
        $verb = $cmdMatch.Groups[1].Value

        if ($script:GateDestructiveVerb.ContainsKey($verb) -and -not $script:GateVerbExempt.Contains($n)) {
            return "$n $($script:GateDestructiveVerb[$verb])"
        }
        if (Test-GateFlag -Tokens $tokenList -Full 'confirm' -Min 4) { return "$n overrides its confirmation prompt" }

        switch ($n) {
            'new-item' {
                $itemType = Get-GateFlagValue -Tokens $tokenList -Full 'itemtype' -Min 1
                if (-not $itemType) { $itemType = Get-GateFlagValue -Tokens $tokenList -Full 'type' -Min 2 }
                if ((Test-GateFlag -Tokens $tokenList -Full 'force' -Min 1) -and "$itemType" -notmatch '^(directory|container)$') {
                    return 'new-item -Force replaces an existing file'
                }
                foreach ($lw in $lower) {
                    if ($script:RxAliasOrFuncPath.IsMatch($lw)) { return 'new-item redefines a command name' }
                }
                return $null
            }
            'tee-object' {
                $toVariable = Test-GateFlag -Tokens $tokenList -Full 'variable' -Min 1
                $appends = Test-GateFlag -Tokens $tokenList -Full 'append' -Min 1
                if (-not $toVariable -and -not $appends) { return 'tee-object overwrites a file' }
                return $null
            }
            { $_ -eq 'copy-item' -or $_ -eq 'move-item' } {
                foreach ($token in $tokenList) {
                    if ($token.Kind -eq 'null' -or ($token.Kind -eq 'const' -and $script:RxGateNullDevice.IsMatch($token.Text))) {
                        return "$n to or from the null device destroys the file"
                    }
                    if (-not $token.Flag) { continue }
                    $isForce = $token.Flag -in 'f', 'fo', 'for', 'forc', 'force'
                    $isCluster = $token.Flag -match '^[a-z]{2,4}$' -and $token.Flag.Contains('f') -and -not $token.Flag.StartsWith('fi') -and -not $token.Flag.StartsWith('fro')
                    if ($isForce -or $isCluster) { return "$n -Force overwrites the destination" }
                }
                foreach ($lw in $lower) {
                    if ($script:RxGateRegistryPath.IsMatch($lw)) { return "$n writes to the registry" }
                    if ($script:RxAliasOrFuncPath.IsMatch($lw)) { return "$n redefines a command name" }
                }
                return $null
            }
            'foreach-object' {
                foreach ($const in $consts) {
                    if ($script:RxGateMemberDeny.IsMatch($const)) { return "foreach-object calls the member '$const' on each object" }
                }
                $memberVal = Get-GateFlagValue -Tokens $tokenList -Full 'membername' -Min 1
                if ($memberVal -eq '<dynamic>' -or ($hasDynamic -and -not $hasBlock)) {
                    return 'foreach-object calls a member whose name is only known at run time'
                }
                return $null
            }
            'new-object' {
                if (Test-GateFlag -Tokens $tokenList -Full 'comobject' -Min 1) { return 'new-object -ComObject creates a COM object the gate cannot inspect' }
                $typeName = Get-GateFlagValue -Tokens $tokenList -Full 'typename' -Min 1
                if (-not $typeName -and $consts.Count -gt 0) { $typeName = $consts[0] }
                $key = ("$typeName".ToLowerInvariant() -replace '^system\.', '' -replace '\[.*$', '')
                if (-not $script:GateSafeType.ContainsKey($key)) { return "new-object creates the unvetted type '$typeName'" }
                return $null
            }
            { $_ -eq 'start-job' -or $_ -eq 'start-threadjob' } {
                if (Test-GateFlag -Tokens $tokenList -Full 'filepath' -Min 1) { return "$n executes an external script file" }
                if ($hasDynamic -and -not $hasBlock) { return "$n runs a script block that is only known at run time" }
                return $null
            }
            'start-process' {
                if ($hasDynamic) { return 'start-process is given a target or arguments that are only known at run time' }
                if (Test-GateFlag -Tokens $tokenList -Full 'verb' -Min 1) { return 'start-process -Verb can elevate the new process' }
                $flat = [System.Collections.Generic.List[string]]::new()
                foreach ($const in $consts) {
                    foreach ($part in ($const -split '\s+')) {
                        if ($part) { $flat.Add($part) }
                    }
                }
                $limit = [Math]::Min($flat.Count, 24)
                for ($i = 0; $i -lt $limit; $i++) {
                    if ($flat[$i].StartsWith('-') -or -not $script:RxCommandWord.IsMatch($flat[$i])) { continue }
                    $rest = [System.Collections.Generic.List[object]]::new()
                    for ($k = $i + 1; $k -lt $flat.Count; $k++) {
                        $rest.Add((ConvertTo-GateTextToken -Text $flat[$k]))
                    }
                    $inner = Get-NamedCommandRisk -Name $flat[$i] -Tokens $rest -Depth ($Depth + 1)
                    if ($inner) { return "start-process launches: $inner" }
                }
                return $null
            }
            { $_ -eq 'invoke-webrequest' -or $_ -eq 'invoke-restmethod' } {
                if (Test-GateFlag -Tokens $tokenList -Full 'outfile' -Min 1) { return "$n -OutFile overwrites a file" }
                if ("$(Get-GateFlagValue -Tokens $tokenList -Full 'method' -Min 1)" -match '^delete$') { return "$n sends a DELETE request" }
                return $null
            }
        }

        if ($verb -in 'set', 'new', 'rename', 'move', 'copy') {
            foreach ($lw in $lower) {
                if ($script:RxGateRegistryPath.IsMatch($lw)) { return "$n writes to the registry" }
                if ($script:RxAliasOrFuncPath.IsMatch($lw)) { return "$n redefines a command name" }
            }
        }
        if (-not $script:GateReadOnlyVerb.Contains($verb) -and (Test-GateFlag -Tokens $tokenList -Full 'force' -Min 2)) {
            return "$n -Force overrides a safety check"
        }
        return $null
    }

    # ---- Native programs ----------------------------------------------------------------------
    if ($script:GateNativeAlways.ContainsKey($n)) { return "$n $($script:GateNativeAlways[$n])" }
    if ($n.StartsWith('pwsh') -or $n.StartsWith('powershell')) { return "$n starts a nested shell the gate cannot inspect" }
    if ($n.StartsWith('mkfs')) { return "$n formats a filesystem" }

    $interpKey = $n
    if (-not $script:GateInterpreter.ContainsKey($interpKey)) {
        $vm = $script:RxVersionedInterp.Match($n)
        if ($vm.Success) { $interpKey = $vm.Groups[1].Value.ToLowerInvariant() }
    }
    if ($script:GateInterpreter.ContainsKey($interpKey)) {
        $letters = $script:GateInterpreter[$interpKey]
        foreach ($token in $tokenList) {
            $txt = $token.Text
            if ($txt -in '--eval', '--command', '--print', '--exec', '--execute' -or $txt -eq '-') { return "$n runs inline code the gate cannot inspect" }
            if ($interpKey -eq 'deno' -and $txt -eq 'eval') { return "$n runs inline code the gate cannot inspect" }
            if ($letters -and $txt.StartsWith('-') -and -not $txt.StartsWith('--') -and $txt.Length -ge 2) {
                $restFlag = $txt.Substring(1)
                if ($restFlag.Length -le 4 -and $restFlag -cmatch '^[a-zA-Z]+$' -and $restFlag -cmatch "[$letters]") {
                    return "$n runs inline code the gate cannot inspect"
                }
                $prefixLen = 0
                foreach ($ch in $restFlag.ToCharArray()) {
                    if ($letters.IndexOf($ch) -ge 0 -and $prefixLen -le 3) {
                        return "$n runs inline code the gate cannot inspect"
                    }
                    if ([char]::IsLetter($ch) -and [int]$ch -lt 128) { $prefixLen++ } else { break }
                }
            }
        }
        $hasScriptArgument = $false
        foreach ($t in $tokenList) {
            if ($t.Kind -ne 'param' -and -not $t.Flag) { $hasScriptArgument = $true; break }
        }
        if ($Piped -and -not $hasScriptArgument) { return "$n reads its program from the pipeline" }
        return $null
    }

    if ($script:GateWrapper.Contains($n)) {
        for ($i = 0; $i -lt $tokenList.Count; $i++) {
            $token = $tokenList[$i]
            if ($token.Kind -eq 'dyn') { return "$n runs a command that is only known at run time" }
            if ($token.Kind -ne 'const' -or $token.Flag -or $token.Text.Contains('=') -or $script:RxDurationOrNum.IsMatch($token.Text)) { continue }
            if ($token.Text -match '\s') {
                $parts = @($token.Text -split '\s+' | Where-Object { $_ })
                if ($parts.Count -gt 0) {
                    $subToks = [System.Collections.Generic.List[object]]::new()
                    for ($k = 1; $k -lt $parts.Count; $k++) { $subToks.Add((ConvertTo-GateTextToken -Text $parts[$k])) }
                    $inner = Get-NamedCommandRisk -Name $parts[0] -Tokens $subToks -Depth ($Depth + 1)
                    if ($inner) { return "$n runs: $inner" }
                }
                continue
            }
            $rest = [System.Collections.Generic.List[object]]::new()
            for ($k = $i + 1; $k -lt $tokenList.Count; $k++) { $rest.Add($tokenList[$k]) }
            $inner = Get-NamedCommandRisk -Name $token.Text -Tokens $rest -Depth ($Depth + 1)
            if ($inner) { return "$n runs: $inner" }
        }
        return $null
    }

    if ($script:GateSafeSubcommand.ContainsKey($n)) {
        if ($tokenList.Count -eq 0) { return $null }
        $subcommand = $null
        foreach ($t in $tokenList) {
            if ($t.Kind -eq 'const' -and -not $t.Flag -and -not $t.Text.StartsWith('/')) {
                $subcommand = $t; break
            }
        }
        if (-not $subcommand -or -not $script:GateSafeSubcommand[$n].Contains($subcommand.Text)) {
            return "$n is used with a subcommand that is not on its read-only list"
        }
        return $null
    }
    if ($n -eq 'service') {
        if ($lower -contains 'status' -or $lower -contains '--status-all') { return $null }
        return 'service changes the state of a system service'
    }
    if ($n -eq 'find') {
        foreach ($lw in $lower) {
            if ($script:RxFindDanger.IsMatch($lw)) { return 'find -delete / -exec deletes files or runs commands' }
        }
        return $null
    }
    if ($n -in 'chmod', 'chown', 'chgrp') {
        foreach ($word in $words) {
            if ($script:RxChmodRecursive.IsMatch($word) -or $word -eq '--recursive') { return "$n -R changes permissions recursively" }
        }
        return $null
    }
    if ($n -eq 'robocopy') {
        foreach ($lw in $lower) {
            if ($script:RxRobocopyDanger.IsMatch($lw)) { return 'robocopy deletes files at the destination or the source' }
        }
        return $null
    }
    if ($n -eq 'rsync') {
        foreach ($lw in $lower) {
            if ($script:RxRsyncDanger.IsMatch($lw)) { return 'rsync deletes files' }
        }
        return $null
    }
    if ($n -eq 'sed') {
        foreach ($word in $words) {
            if ($script:RxSedInPlace.IsMatch($word)) { return 'sed -i overwrites files in place' }
        }
        return $null
    }
    if ($n -in 'awk', 'gawk', 'mawk') {
        for ($i = 0; $i -lt $lower.Count; $i++) {
            $lw = $lower[$i]
            if ($lw.Contains('system(') -or $lw.Contains('system (') -or $lw.Contains('|&')) { return "$n executes external commands" }
            if (($lw -eq '-i' -or $lw -eq '--include') -and $i + 1 -lt $lower.Count -and $lower[$i + 1] -eq 'inplace') {
                return "$n -i inplace overwrites files in place"
            }
        }
        return $null
    }
    if ($n -eq 'git') { return Get-GitCommandRisk -Word $words.ToArray() -HasDynamic $hasDynamic }

    if ($n -eq 'curl') {
        for ($i = 0; $i -lt $words.Count; $i++) {
            $w = $words[$i]
            if ($script:RxCurlOut.IsMatch($w)) { return 'curl writes its download to a file' }
            if ($script:RxCurlUpload.IsMatch($w)) { return 'curl uploads a file' }
            $wl = $lower[$i]
            if ($wl -eq '-xdelete' -or $wl -eq '--request=delete' -or (($w -ceq '-X' -or $wl -eq '--request') -and $i + 1 -lt $lower.Count -and $lower[$i + 1] -eq 'delete')) {
                return 'curl sends a DELETE request'
            }
        }
    }
    if ($n -eq 'wget') {
        foreach ($w in $words) {
            if ($script:RxWgetOut.IsMatch($w)) { return 'wget writes its download to a file' }
        }
    }

    if (-not $script:GateReadOnlyNative.Contains($n)) {
        for ($i = 0; $i -lt $lower.Count; $i++) {
            $word = $lower[$i]
            $cleanWord = (($word -replace '^(--?|/)', '') -split '=')[0]
            if ($script:RxGateDestructiveWord.IsMatch($cleanWord)) {
                return "$n is called with the destructive-sounding argument '$word'"
            }
            $bare = $script:RxExeExt.Replace(($word -split '[\\/]')[-1], '')
            if ($script:GateShell.Contains($bare) -or $bare.StartsWith('pwsh') -or $bare.StartsWith('powershell')) {
                for ($j = $i + 1; $j -lt $lower.Count; $j++) {
                    if ($script:RxShellExecFlag.IsMatch($lower[$j])) {
                        return "$n hands a command line to the shell '$bare'"
                    }
                }
            }
        }
        foreach ($const in $consts) {
            $parts = @($const -split '\s+' | Where-Object { $_ })
            if ($parts.Count -lt 2 -or -not $script:RxCommandWord.IsMatch($parts[0])) { continue }
            $partTokens = [System.Collections.Generic.List[object]]::new()
            for ($k = 1; $k -lt $parts.Count; $k++) { $partTokens.Add((ConvertTo-GateTextToken -Text $parts[$k])) }
            $inner = Get-NamedCommandRisk -Name $parts[0] -Tokens $partTokens -Depth ($Depth + 1)
            if ($inner) { return "$n is given a command line: $inner" }
        }
    }
    return $null
}

function Get-CommandRisk {
    # Returns the reasons a command must not run without confirmation. An empty result means "safe".
    param([string]$Command)

    if ([string]::IsNullOrWhiteSpace($Command)) { return @() }

    $reasons = [System.Collections.Generic.List[string]]::new()
    try {
        # Escape sequences, bidi overrides and zero-width characters can make the prompt show something
        # other than what would run.
        $hasBadChars = if (Test-NTAIRustActive) {
            [NewTerminalAI.RustNativeBridge]::HasDisallowedChars($Command)
        } else {
            $script:RxDisallowedChars.IsMatch($Command)
        }
        if ($hasBadChars) { $reasons.Add('contains control or invisible formatting characters') }

        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($Command, [ref]$tokens, [ref]$errors)
        if ($errors -and $errors.Count -gt 0) {
            $reasons.Add("cannot be parsed, so it cannot be checked ($($errors[0].Message))")
            return $reasons.ToArray()
        }

        $ns = $script:GateAstNamespace
        foreach ($node in $ast.FindAll({ $true }, $true)) {
            $typeName = $node.GetType().FullName

            if ($typeName -eq "${ns}CommandAst") {
                $name = $node.GetCommandName()
                $elements = $node.CommandElements
                if (-not $name) {
                    if ($elements[0].GetType().FullName -ne "${ns}ScriptBlockExpressionAst") {
                        $reasons.Add('invokes a command whose name is only known at run time')
                    }
                    continue
                }
                $commandTokens = [System.Collections.Generic.List[object]]::new()
                for ($i = 1; $i -lt $elements.Count; $i++) {
                    foreach ($tok in @(ConvertTo-GateToken -Element $elements[$i])) {
                        $commandTokens.Add($tok)
                    }
                }
                $pipeline = $node.Parent
                $piped = $pipeline -and $pipeline.GetType().FullName -eq "${ns}PipelineAst" -and $pipeline.PipelineElements.Count -gt 1 -and -not [object]::ReferenceEquals($pipeline.PipelineElements[0], $node)
                $risk = Get-NamedCommandRisk -Name $name -Tokens $commandTokens -Piped ([bool]$piped)
                if ($risk) { $reasons.Add($risk) }
            }
            elseif ($typeName -eq "${ns}FileRedirectionAst") {
                if (-not $node.Append) {
                    $target = $node.Location
                    $targetType = $target.GetType().FullName
                    $toNull = ($targetType -eq "${ns}VariableExpressionAst" -and $target.VariablePath.UserPath -eq 'null') -or
                        ($targetType -eq "${ns}StringConstantExpressionAst" -and $script:RxGateNullDevice.IsMatch($target.Value))
                    if (-not $toNull) { $reasons.Add("'>' redirection overwrites a file") }
                }
            }
            elseif ($typeName -eq "${ns}InvokeMemberExpressionAst") {
                if ($node.Member.GetType().FullName -ne "${ns}StringConstantExpressionAst") {
                    $reasons.Add('calls a method whose name is only known at run time')
                    continue
                }
                $member = [string]$node.Member.Value
                if ($node.Static) {
                    if ($node.Expression.GetType().FullName -ne "${ns}TypeExpressionAst") {
                        $reasons.Add('calls a static method on a type that is only known at run time')
                        continue
                    }
                    $fullTypeName = $node.Expression.TypeName.FullName
                    $key = ($fullTypeName.ToLowerInvariant() -replace '^system\.', '' -replace '\[.*$', '')
                    $allowed = $script:GateSafeType.ContainsKey($key)
                    if ($allowed -and $member -eq 'new') { $allowed = $script:GateSafeType[$key] -eq '.' }
                    elseif ($allowed) { $allowed = $member -match $script:GateSafeType[$key] }
                    if (-not $allowed) { $reasons.Add("calls [$fullTypeName]::$member, which is not on the vetted list") }
                }
                else {
                    $firstArgument = $null
                    if ($node.Arguments -and $node.Arguments.Count -gt 0) { $firstArgument = $node.Arguments[0] }
                    if ($script:RxGateMemberDeny.IsMatch($member)) {
                        $reasons.Add("calls the method .$member()")
                    }
                    elseif ($member -in 'ForEach', 'Where' -and $firstArgument) {
                        $argType = $firstArgument.GetType().FullName
                        if ($argType -eq "${ns}StringConstantExpressionAst") {
                            if ($script:RxGateMemberDeny.IsMatch($firstArgument.Value)) {
                                $reasons.Add("calls the method .$($firstArgument.Value)() through .$member()")
                            }
                        } elseif ($argType -ne "${ns}ScriptBlockExpressionAst") {
                            $reasons.Add("calls a dynamically chosen member through .$member()")
                        }
                    }
                    elseif ($member -eq 'GetType' -and $firstArgument) {
                        $reasons.Add('looks up a type by name at run time')
                    }
                }
            }
            elseif ($typeName -eq "${ns}VariableExpressionAst") {
                if ($node.VariablePath.IsDriveQualified) {
                    $drive = $node.VariablePath.DriveName
                    if ($drive -eq 'alias') {
                        $reasons.Add('uses the alias: drive, which can redefine command names')
                    } elseif ($drive -eq 'function') {
                        $reasons.Add('uses the function: drive, which can redefine command names')
                    }
                }
            }
            elseif ($typeName -eq "${ns}UsingStatementAst") {
                $reasons.Add('loads a module or assembly with a using statement')
            }
        }
    }
    catch {
        $reasons.Add("could not be analysed ($($_.Exception.Message))")
    }

    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $unique = [System.Collections.Generic.List[string]]::new($reasons.Count)
    foreach ($r in $reasons) {
        if ($seen.Add($r)) { $unique.Add($r) }
    }
    return $unique.ToArray()
}

function Test-CommandSafety {
    # $true only when the gate found nothing to flag. Parse failures and analysis errors return $false.
    param([string]$Command)

    return (@(Get-CommandRisk -Command $Command).Count -eq 0)
}

function Test-CommandSafetyBatch {
    # Evaluates an array of commands and returns [pscustomobject]@{ Command; Safe; Reasons } for each.
    # Uses the single-FFI Rust standalone DFA/AST batch engine when active, or pure PowerShell fallback.
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string[]]$Commands
    )

    if ($Commands.Count -eq 0) { return @() }

    if (Test-NTAIRustActive) {
        $joined = [string]::Join("`0", $Commands)
        $rawOut = [NewTerminalAI.RustNativeBridge]::ClassifyCommandBatch($joined)
        $parts = $rawOut.Split([char]0)
        $results = [System.Collections.Generic.List[object]]::new($Commands.Count)
        for ($i = 0; $i -lt $Commands.Count; $i++) {
            $summary = if ($i -lt $parts.Length) { $parts[$i] } else { '' }
            $reasons = if ($summary) { @($summary.Split("`n")) } else { @() }
            $results.Add([pscustomobject]@{
                Command = $Commands[$i]
                Safe    = ($reasons.Count -eq 0)
                Reasons = $reasons
            })
        }
        return $results.ToArray()
    }

    $results = [System.Collections.Generic.List[object]]::new($Commands.Count)
    foreach ($cmd in $Commands) {
        $reasons = @(Get-CommandRisk -Command $cmd)
        $results.Add([pscustomobject]@{
            Command = $cmd
            Safe    = ($reasons.Count -eq 0)
            Reasons = $reasons
        })
    }
    return $results.ToArray()
}

function Show-CommandRisk {
    param(
        [string]$Command,
        [string[]]$Risk
    )

    Write-Host "⚠️  Potentially harmful command detected" -ForegroundColor Red
    Write-Host "   $Command" -ForegroundColor Yellow
    foreach ($reason in $Risk) {
        Write-Host "   - $reason" -ForegroundColor Yellow
    }
}

function Confirm-FlaggedCommand {
    # A flagged command only runs after the full word "yes"; a reflexive "y" is not enough.
    param(
        [string]$Command,
        [string[]]$Risk
    )

    Show-CommandRisk -Command $Command -Risk $Risk
    $answer = Read-Host "Type 'yes' to run it anyway"
    return ("$answer".Trim() -eq 'yes')
}
#endregion Safety gate

function Initialize-HistoryList {
    if ($null -eq $script:UserHistory) {
        $script:UserHistory = [System.Collections.Generic.List[object]]::new()
    } elseif ($script:UserHistory -isnot [System.Collections.Generic.List[object]]) {
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($item in @($script:UserHistory)) {
            $list.Add($item)
        }
        $script:UserHistory = $list
    }
}

function Add-ToHistory {
    param(
        [string]$Request,
        [string]$Command,
        [bool]$Executed
    )

    Initialize-HistoryList

    $safeRequest = if ($Request) { Protect-SensitiveText -Text $Request } else { '' }
    $safeCommand = if ($Command) { Protect-SensitiveText -Text $Command } else { '' }

    $entry = @{
        Timestamp = Get-Date
        Request = $safeRequest
        Command = $safeCommand
        Executed = $Executed
        Context = Get-ContextInfo
    }

    $script:UserHistory.Add($entry)

    # Keep only last 50 entries in O(1) amortized time
    if ($script:UserHistory.Count -gt $script:HistoryMaxEntries) {
        $excess = $script:UserHistory.Count - $script:HistoryMaxEntries
        $script:UserHistory.RemoveRange(0, $excess)
    }

    if ($env:NEWTERMINAL_AI_HISTORY_FILE) {
        try {
            Save-CommandHistory -Path $env:NEWTERMINAL_AI_HISTORY_FILE
        } catch {
            Write-Warning "Failed to persist command history: $($_.Exception.Message)"
        }
    }
}

function Save-CommandHistory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    Initialize-HistoryList
    $serializable = [System.Collections.Generic.List[object]]::new($script:UserHistory.Count)
    foreach ($entry in $script:UserHistory) {
        $ts = if ($entry.Timestamp -is [datetime]) { $entry.Timestamp.ToString('o') } else { [string]$entry.Timestamp }
        $pt = if ($entry.Context -and $entry.Context.PathType) { [string]$entry.Context.PathType } else { 'General Directory' }
        $serializable.Add(@{
            Timestamp = $ts
            Request   = Protect-SensitiveText -Text ([string]$entry.Request)
            Command   = Protect-SensitiveText -Text ([string]$entry.Command)
            Executed  = [bool]$entry.Executed
            Context   = @{ PathType = $pt }
        })
    }
    $json = ConvertTo-Json -InputObject $serializable.ToArray() -Depth 4
    Write-AtomicUtf8File -Path $Path -Content $json -RestrictPermissions
}

function Import-CommandHistory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        $parsed = @($raw | ConvertFrom-Json -ErrorAction Stop)
        $list = [System.Collections.Generic.List[object]]::new()
        $startIdx = [Math]::Max(0, $parsed.Count - $script:HistoryMaxEntries)
        for ($i = $startIdx; $i -lt $parsed.Count; $i++) {
            $item = $parsed[$i]
            $ts = Get-Date
            if ($item.Timestamp) {
                $parsedDt = [datetime]::MinValue
                if ([datetime]::TryParse([string]$item.Timestamp, [ref]$parsedDt)) { $ts = $parsedDt }
            }
            $pt = if ($item.Context -and $item.Context.PathType) { [string]$item.Context.PathType } else { 'General Directory' }
            $list.Add(@{
                Timestamp = $ts
                Request   = Protect-SensitiveText -Text ([string]$item.Request)
                Command   = Protect-SensitiveText -Text ([string]$item.Command)
                Executed  = [bool]$item.Executed
                Context   = @{ PathType = $pt }
            })
        }
        $script:UserHistory = $list
    } catch {
        Write-Warning "Could not load command history from ${Path}: $($_.Exception.Message)"
    }
}

function Get-UniqueWordSet {
    param([string]$Text)
    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    if (-not [string]::IsNullOrEmpty($Text)) {
        foreach ($m in $script:RxWordToken.Matches($Text)) {
            if ($m.Length -ge 2) {
                [void]$set.Add($m.Value.ToLowerInvariant())
            }
        }
    }
    return $set
}

function Find-RelevantHistory {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Query,
        [object[]]$History = $null,
        [string]$PathType = '',
        [int]$TopK = 5
    )

    $source = if ($null -ne $History) { @($History) } else { Initialize-HistoryList; $script:UserHistory.ToArray() }
    $count = $source.Count
    if ($count -eq 0 -or $TopK -le 0) { return @() }

    $scores = $null
    if (Test-NTAIRustActive) {
        $sb = [System.Text.StringBuilder]::new($count * 48)
        for ($i = 0; $i -lt $count; $i++) {
            if ($i -gt 0) { [void]$sb.Append([char]0) }
            $e = $source[$i]
            $req = if ($e.Request) { ([string]$e.Request).Replace([char]0, ' ').Replace([char]0x1F, ' ') } else { '' }
            $cmd = if ($e.Command) { ([string]$e.Command).Replace([char]0, ' ').Replace([char]0x1F, ' ') } else { '' }
            $pt = if ($e.Context -and $e.Context.PathType) { ([string]$e.Context.PathType).Replace([char]0, ' ').Replace([char]0x1F, ' ') } else { '' }
            [void]$sb.Append($req).Append([char]0x1F).Append($cmd).Append([char]0x1F).Append($pt)
        }
        $scores = [NewTerminalAI.RustNativeBridge]::ScoreHistoryBatch($Query, $PathType, $sb.ToString(), $count)
    } else {
        $qTokens = Get-UniqueWordSet -Text $Query
        $qLen = [double]$qTokens.Count
        $curPt = $PathType.Trim()
        $scores = [double[]]::new($count)
        for ($i = 0; $i -lt $count; $i++) {
            $e = $source[$i]
            $score = 0.0
            if ($qLen -gt 0.0) {
                $reqTokens = Get-UniqueWordSet -Text ([string]$e.Request)
                if ($reqTokens.Count -gt 0) {
                    $hits = 0
                    foreach ($qt in $qTokens) {
                        if ($reqTokens.Contains($qt)) { $hits++ }
                    }
                    $union = [double]($qTokens.Count + $reqTokens.Count - $hits)
                    if ($union -gt 0.0) { $score += 0.55 * ($hits / $union) }
                }
                $cmdTokens = Get-UniqueWordSet -Text ([string]$e.Command)
                if ($cmdTokens.Count -gt 0) {
                    $hits = 0
                    foreach ($qt in $qTokens) {
                        if ($cmdTokens.Contains($qt)) { $hits++ }
                    }
                    $score += 0.25 * ($hits / $qLen)
                }
            }
            $entryPt = if ($e.Context -and $e.Context.PathType) { ([string]$e.Context.PathType).Trim() } else { '' }
            if ($curPt -and $entryPt.Equals($curPt, [System.StringComparison]::OrdinalIgnoreCase)) {
                $score += 0.10
            }
            $score += 0.10 * ([double]($i + 1) / [double]$count)
            $scores[$i] = [Math]::Round($score, 6, [System.MidpointRounding]::AwayFromZero)
        }
    }

    $ranked = [System.Collections.Generic.List[object]]::new($count)
    for ($i = 0; $i -lt $count; $i++) {
        $ranked.Add([pscustomobject]@{
            Index          = $i
            RelevanceScore = $scores[$i]
            Entry          = $source[$i]
        })
    }
    $sorted = $ranked | Sort-Object -Property @{ Expression = 'RelevanceScore'; Descending = $true }, @{ Expression = 'Index'; Descending = $true }
    $take = [Math]::Min($TopK, $count)
    $out = [System.Collections.Generic.List[object]]::new($take)
    $taken = 0
    foreach ($item in $sorted) {
        if ($taken -ge $take) { break }
        $out.Add([pscustomobject]@{
            Request        = $item.Entry.Request
            Command        = $item.Entry.Command
            Executed       = $item.Entry.Executed
            Context        = $item.Entry.Context
            RelevanceScore = $item.RelevanceScore
        })
        $taken++
    }
    return $out.ToArray()
}

function Show-CommandHistory {
    param([int]$Last = 10)

    Initialize-HistoryList

    if ($script:UserHistory.Count -eq 0) {
        Write-AIResponse "No command history available" "info"
        return
    }

    $take = [Math]::Min($Last, $script:UserHistory.Count)
    $start = $script:UserHistory.Count - $take

    Write-AIResponse "Recent Command History:" "info"
    Write-Host ""

    for ($i = 0; $i -lt $take; $i++) {
        $entry = $script:UserHistory[$start + $i]
        if ($entry -and $entry.Timestamp) {
            $status = if ($entry.Executed) { "[OK]" } else { "[FAIL]" }
            $timeStr = $entry.Timestamp.ToString("HH:mm:ss")

            Write-Host "[$($i+1)] " -NoNewline -ForegroundColor Cyan
            Write-Host "$status " -NoNewline
            Write-Host "$timeStr " -NoNewline -ForegroundColor Gray
            Write-Host "'$($entry.Request)'" -ForegroundColor Yellow
            Write-Host "    -> " -NoNewline -ForegroundColor Gray
            Write-Host "$($entry.Command)" -ForegroundColor White

            if ($entry.Context -and $entry.Context.PathType -ne "General Directory") {
                Write-Host "    [DIR] $($entry.Context.PathType)" -ForegroundColor DarkGray
            }
            Write-Host ""
        }
    }
}

function Clear-CommandHistory {
    $script:UserHistory = [System.Collections.Generic.List[object]]::new()
    Write-AIResponse "Command history cleared" "success"
}

function Write-CommandOutput {
    # Prints formatter output line by line, dropping the blank lines Out-String puts around tables.
    param([Parameter(ValueFromPipeline = $true)][string]$Line)

    begin {
        $started = $false
        $pendingBlank = 0
    }
    process {
        if ([string]::IsNullOrWhiteSpace($Line)) {
            if ($started) { $pendingBlank++ }
            return
        }
        while ($pendingBlank -gt 0) { Write-Host ""; $pendingBlank-- }
        $started = $true
        Write-Host $Line
    }
}

function Invoke-GeneratedCommand {
    # Runs a command that passed the safety gate or was explicitly confirmed, and records it.
    # Every entry point (ai, aia, nl, AI> REPL) executes through here.
    param(
        [string]$Request,
        [string]$Command,
        [switch]$Quiet
    )

    Set-Variable -Name LASTEXITCODE -Value 0 -Scope Global

    try {
        Invoke-Expression $Command 2>&1 | Out-String -Stream | Write-CommandOutput

        $exitCode = $LASTEXITCODE
        if ($exitCode) {
            if ($Quiet) {
                Write-Host "❌ Exit code: $exitCode" -ForegroundColor Red
            } else {
                Write-AIResponse "Command completed with exit code: $exitCode" "warning"
            }
        } elseif (-not $Quiet) {
            Write-AIResponse "Command executed successfully" "success"
        }

        Add-ToHistory -Request $Request -Command $Command -Executed $true
    } catch {
        if ($Quiet) {
            Write-Host "❌ $($_.Exception.Message)" -ForegroundColor Red
        } else {
            Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
            Write-AIResponse "Execution failed" "error"
        }
        Add-ToHistory -Request $Request -Command $Command -Executed $false
    }
}

function Invoke-AICommand {
    # -AutoExecute     run a command that passes the safety gate without asking
    # -CleanOutput     compact output
    # -ConfirmFlagged  with -AutoExecute: ask for a typed "yes" on a flagged command instead of refusing it
    param(
        [string]$NaturalLanguage,
        [switch]$AutoExecute,
        [switch]$CleanOutput,
        [switch]$ConfirmFlagged
    )

    if (-not "$NaturalLanguage".Trim()) {
        if (-not $CleanOutput) {
            Write-AIResponse "Please provide a command request" "warning"
        }
        return
    }

    if (-not (Test-OllamaConnection)) {
        if ($CleanOutput) {
            Write-Host "⚠️  Ollama not running" -ForegroundColor Yellow
        } else {
            Write-AIResponse "Ollama is not running. Please start Ollama first." "error"
            Write-AIResponse "Tip: Run 'ollama serve' in another terminal" "info"
        }
        return
    }

    if (-not $CleanOutput) {
        $context = Get-ContextInfo
        Write-AIResponse "Context: $($context.PathType)" "info"
        if ($context.GitBranch) {
            Write-AIResponse "Git: $($context.GitBranch) - $($context.GitStatus)" "info"
        }
        Show-ThinkingAnimation -Message "Analyzing your request" -DurationMs 1500
    }

    $command = $null
    try {
        $command = Get-CommandSuggestion -NaturalLanguage $NaturalLanguage
    } catch {
        if ($CleanOutput) {
            Write-Host "❌ $($_.Exception.Message)" -ForegroundColor Red
        } else {
            Write-AIResponse "$($_.Exception.Message)" "error"
            Write-AIResponse "Tip: check that the model is pulled ('ollama pull $script:OllamaModel')" "info"
        }
        Add-ToHistory -Request $NaturalLanguage -Command "" -Executed $false
        return
    }

    if ($command) {
        $command = ConvertTo-CleanCommand -Response $command
    }

    if (-not $command) {
        if ($CleanOutput) {
            Write-Host "❌ Could not understand: '$NaturalLanguage'" -ForegroundColor Red
        } else {
            Write-AIResponse "Could not generate command for: '$NaturalLanguage'" "error"
            Write-AIResponse "Tip: Try rephrasing your request or being more specific" "info"
        }
        Add-ToHistory -Request $NaturalLanguage -Command "" -Executed $false
        return
    }

    if (-not $CleanOutput) {
        Write-AIResponse "Generated Command:" "command"
        Write-Host "    $command" -ForegroundColor White -BackgroundColor DarkBlue
        Write-Host ""
    }

    $risk = @(Get-CommandRisk -Command $command)

    if ($AutoExecute) {
        if ($risk.Count -gt 0) {
            if ($ConfirmFlagged) {
                if (Confirm-FlaggedCommand -Command $command -Risk $risk) {
                    Invoke-GeneratedCommand -Request $NaturalLanguage -Command $command -Quiet:$CleanOutput
                } else {
                    Write-Host "Command cancelled" -ForegroundColor Gray
                    Add-ToHistory -Request $NaturalLanguage -Command $command -Executed $false
                }
                return
            }

            Show-CommandRisk -Command $command -Risk $risk
            Write-Host "   Not run. Use 'ai `"<request>`"' to review and confirm it." -ForegroundColor Gray
            Add-ToHistory -Request $NaturalLanguage -Command $command -Executed $false
            return
        }

        if ($CleanOutput) {
            Write-Host "💻 " -NoNewline -ForegroundColor Cyan
            Write-Host "$command" -ForegroundColor Yellow
        }

        Invoke-GeneratedCommand -Request $NaturalLanguage -Command $command -Quiet:$CleanOutput
        return
    }

    if ($risk.Count -gt 0) {
        if (Confirm-FlaggedCommand -Command $command -Risk $risk) {
            Invoke-GeneratedCommand -Request $NaturalLanguage -Command $command -Quiet:$CleanOutput
        } else {
            Write-AIResponse "Command cancelled by user" "info"
            Add-ToHistory -Request $NaturalLanguage -Command $command -Executed $false
        }
        return
    }

    $confirmation = Read-Host "Execute this command? [y/N/e(dit)]"

    switch ("$confirmation".ToLower()) {
        'y' {
            Write-AIResponse "Executing command..." "info"
            Invoke-GeneratedCommand -Request $NaturalLanguage -Command $command -Quiet:$CleanOutput
        }
        'e' {
            Write-Host "Edit command: " -NoNewline -ForegroundColor Cyan
            $editedCommand = Read-Host
            if ("$editedCommand".Trim()) {
                $editedRisk = @(Get-CommandRisk -Command $editedCommand)
                if ($editedRisk.Count -gt 0 -and -not (Confirm-FlaggedCommand -Command $editedCommand -Risk $editedRisk)) {
                    Write-AIResponse "Command cancelled by user" "info"
                    Add-ToHistory -Request $NaturalLanguage -Command $editedCommand -Executed $false
                } else {
                    Write-AIResponse "Executing edited command..." "info"
                    Invoke-GeneratedCommand -Request $NaturalLanguage -Command $editedCommand -Quiet:$CleanOutput
                }
            }
        }
        default {
            Write-AIResponse "Command cancelled by user" "info"
            Add-ToHistory -Request $NaturalLanguage -Command $command -Executed $false
        }
    }
}

function Start-ReplLoop {
    param(
        [string]$Title,
        [string]$Hint,
        [string]$PromptPrefix = "",
        [switch]$ConfirmFlagged
    )

    Write-Host $Title -ForegroundColor Green
    Write-Host $Hint -ForegroundColor Gray
    Write-Host ""

    :repl while ($true) {
        $context = Get-ContextInfo

        $prompt = if ($PromptPrefix) { "$PromptPrefix>" } else { ">" }
        if ($context.GitBranch) {
            $prompt = if ($PromptPrefix) { "$PromptPrefix($($context.GitBranch))>" } else { "($($context.GitBranch)) >" }
        }

        Write-Host "$prompt " -NoNewline -ForegroundColor Cyan
        $userInput = Read-Host

        if ($null -eq $userInput) {
            break repl
        }

        switch ($userInput.ToLower().Trim()) {
            'exit' {
                Write-Host "👋 Goodbye!" -ForegroundColor Green
                break repl
            }
            'history' {
                Show-CommandHistory -Last 10
                continue
            }
            'clear' {
                Clear-Host
                Write-Host $Title -ForegroundColor Green
                Write-Host $Hint -ForegroundColor Gray
                Write-Host ""
                continue
            }
            'help' {
                Write-Host "Available commands:" -ForegroundColor Yellow
                Write-Host "  exit     - Exit AI terminal" -ForegroundColor Cyan
                Write-Host "  history  - Show command history" -ForegroundColor Cyan
                Write-Host "  clear    - Clear screen" -ForegroundColor Cyan
                Write-Host "  help     - Show this help" -ForegroundColor Cyan
                Write-Host "  Or describe what you want to do in natural language!" -ForegroundColor Green
                continue
            }
            default {
                if ($userInput.Trim()) {
                    Invoke-AICommand -NaturalLanguage $userInput -AutoExecute -CleanOutput -ConfirmFlagged:$ConfirmFlagged
                    Write-Host ""
                }
            }
        }
    }
}

function Start-NLMode {
    Start-ReplLoop -Title "🤖 AI Terminal" -Hint "Type commands in natural language. Type 'exit' to quit."
}

function Invoke-AICommandAuto {
    param([string]$NaturalLanguage)
    Invoke-AICommand -NaturalLanguage $NaturalLanguage -AutoExecute -CleanOutput
}

Set-Alias -Name "ai" -Value "Invoke-AICommand"
Set-Alias -Name "aia" -Value "Invoke-AICommandAuto"
Set-Alias -Name "nl" -Value "Start-NLMode"

function Start-AITerminal {
    Start-ReplLoop -Title "🤖 AI Terminal - Natural Language Interface" -Hint "Describe what you want to do in plain English. Type 'exit' to quit." -PromptPrefix "AI" -ConfirmFlagged
}

function Test-InteractiveSession {
    try {
        if ($Host.Name -ne 'ConsoleHost') { return $false }
        if (-not [Environment]::UserInteractive) { return $false }
        if ([Console]::IsInputRedirected) { return $false }

        $arguments = @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)
        $switch = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') { '^[-/]' } else { '^-' }
        if ($arguments -match "${switch}noe") { return $true }
        if ($arguments.Count -gt 0 -and $arguments[0] -notmatch $switch) { return $false }
        if ($arguments -match "${switch}(noni\w*|c|com\w*|cwa|f|fi\w*|e|ec|enc\w*)$") { return $false }
        return $true
    } catch {
        return $false
    }
}

if ($env:NEWTERMINAL_AI_HISTORY_FILE -and (Test-Path -LiteralPath $env:NEWTERMINAL_AI_HISTORY_FILE)) {
    Import-CommandHistory -Path $env:NEWTERMINAL_AI_HISTORY_FILE
}

# Export module members
Export-ModuleMember -Function @(
    'Invoke-AICommand',
    'Invoke-AICommandAuto',
    'Start-NLMode',
    'Start-AITerminal',
    'Test-OllamaConnection',
    'Show-CommandHistory',
    'Clear-CommandHistory',
    'Get-ContextInfo',
    'Add-ToHistory',
    'Show-ThinkingAnimation',
    'Protect-SensitiveText',
    'Get-NaturalLanguageIntent',
    'Find-RelevantHistory',
    'Test-CommandSafetyBatch',
    'Get-NTAIAcceleratorStatus',
    'Save-CommandHistory',
    'Import-CommandHistory'
) -Alias @('ai', 'aia', 'nl')

if (-not $env:NEWTERMINAL_AI_NO_AUTOSTART -and (Test-InteractiveSession)) {
    Write-Host "[SUCCESS $(Get-Date -Format 'HH:mm:ss')] AI Terminal $script:ModuleVersion loaded! Starting natural language interface..." -ForegroundColor Green
    Start-Sleep -Milliseconds 500
    Start-AITerminal
}
