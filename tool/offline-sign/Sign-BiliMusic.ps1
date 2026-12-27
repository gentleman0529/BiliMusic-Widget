# Windows PowerShell 5.1. Offline helper for the ORIGINAL Android build computer.
# Only Android's standard debug key is supported. No key or password is requested.
$ErrorActionPreference = 'Stop'
$apkName = 'BiliMusic-Widget-1.12.1-arm64-v8a.apk'
$temporaryFile = $null

function Find-AndroidSigner {
    $roots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk")
    foreach ($root in $roots) {
        if (!$root -or $root -notmatch '^[A-Za-z]:[\\/]') { continue }
        $tools = Join-Path $root 'build-tools'
        if (!(Test-Path -LiteralPath $tools -PathType Container)) { continue }
        $versions = Get-ChildItem -LiteralPath $tools -Directory |
            Where-Object { $_.Name -match '^\d{1,3}\.\d{1,3}\.\d{1,3}$' -and ([version]$_.Name).Major -ge 30 } |
            Sort-Object -Property { [version]$_.Name } -Descending
        foreach ($version in $versions) {
            $file = Join-Path $version.FullName 'apksigner.bat'
            if (Test-Path -LiteralPath $file -PathType Leaf) { return $file }
        }
    }
    throw 'Install Android SDK Build-Tools 30+ using Android Studio, or set ANDROID_HOME to your SDK.'
}

function Find-AndroidJava {
    $roots = @("$env:ProgramFiles\Android\Android Studio\jbr",
               "$env:LOCALAPPDATA\Programs\Android Studio\jbr", $env:JAVA_HOME)
    foreach ($root in $roots) {
        if (!$root -or $root -notmatch '^[A-Za-z]:[\\/]') { continue }
        if (Test-Path -LiteralPath (Join-Path $root 'bin\java.exe') -PathType Leaf) { return $root }
    }
    throw 'Could not find the Android Studio JBR. Set JAVA_HOME to a local JDK 17 directory.'
}

function Invoke-AndroidSigner([string]$operation, [string]$packagePath) {
    # Pass literal, quoted paths through the child process environment. No delayed expansion.
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = "$env:SystemRoot\System32\cmd.exe"
    $start.WorkingDirectory = [IO.Path]::GetDirectoryName($signer)
    $start.UseShellExecute = $false
    $start.EnvironmentVariables['JAVA_HOME'] = $javaHome
    $start.EnvironmentVariables['BM_SIGNER'] = $signer
    $start.EnvironmentVariables['BM_OUTPUT'] = $packagePath
    if ($operation -eq 'sign') {
        $start.EnvironmentVariables['BM_INPUT'] = $apk
        $start.EnvironmentVariables['BM_KEYSTORE'] = $key
        # Android SDK default debug convention only. No custom credentials are handled.
        $start.EnvironmentVariables['BM_DEBUG_DEFAULT'] = 'android'
        $start.Arguments = '/d /v:off /s /c ""%BM_SIGNER%" sign --ks "%BM_KEYSTORE%" --ks-key-alias androiddebugkey --ks-pass env:BM_DEBUG_DEFAULT --key-pass env:BM_DEBUG_DEFAULT --v4-signing-enabled false --out "%BM_OUTPUT%" "%BM_INPUT%""'
    } else {
        $start.RedirectStandardOutput = $true
        $start.Arguments = '/d /v:off /s /c ""%BM_SIGNER%" verify --print-certs "%BM_OUTPUT%""'
    }
    $process = [Diagnostics.Process]::Start($start)
    try {
        if ($operation -eq 'verify') { $info = $process.StandardOutput.ReadToEnd() }
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            throw "apksigner $operation failed. Check the SDK and the original debug key. Do not uninstall the old app."
        }
        if ($operation -eq 'verify') {
            $digests = [regex]::Matches($info, '(?m)^Signer #1 certificate SHA-256 digest:[ \t]*([0-9A-Fa-f]{64})[ \t]*\r?$')
            if ($digests.Count -ne 1) { throw 'Cannot read a unique SHA-256 signing certificate digest. Keep the installed app.' }
            return $digests[0].Groups[1].Value
        }
    } finally {
        $process.Dispose()
    }
}

try {
    Write-Host 'Use this only on the PC and Windows account that built the installed widget app with the default debug key.'
    Write-Host 'Keep your keystore private. This helper will not create a replacement key.'
    if ($PSScriptRoot -notmatch '^[A-Za-z]:[\\/]' -or $env:USERPROFILE -notmatch '^[A-Za-z]:[\\/]') {
        throw 'Extract the package to a local drive and run it from a local user account.'
    }
    $apk = Join-Path $PSScriptRoot $apkName
    $sums = Join-Path $PSScriptRoot 'SHA256SUMS.txt'
    if (![IO.File]::Exists($apk) -or ![IO.File]::Exists($sums)) {
        throw "Extract the whole ZIP first. Keep $apkName and SHA256SUMS.txt next to these scripts."
    }
    $pattern = '^([0-9a-fA-F]{64}) [ *]' + [regex]::Escape($apkName) + '$'
    $entries = @([IO.File]::ReadAllLines($sums) | Where-Object { $_ -cmatch $pattern })
    if ($entries.Count -ne 1) { throw 'Missing or ambiguous SHA-256 entry for the ARM64 APK.' }
    $expected = $entries[0].Substring(0, 64)
    if ((Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash -ne $expected) {
        throw 'The APK checksum does not match. Stop and get a fresh copy of the package.'
    }
    Write-Host 'Input APK checksum verified.'
    $key = Join-Path $env:USERPROFILE '.android\debug.keystore'
    if (![IO.File]::Exists($key)) {
        throw 'Existing .android\debug.keystore not found. Use the original build computer and account.'
    }
    $signer = Find-AndroidSigner
    $javaHome = Find-AndroidJava
    $folder = Join-Path $PSScriptRoot 'signed'
    $directory = [IO.Directory]::CreateDirectory($folder)
    if ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'The signed directory must be a real local folder, not a shortcut or junction.'
    }
    $output = Join-Path $folder 'BiliMusic-Widget-1.12.1-arm64-v8a-signed.apk'
    if (Test-Path -LiteralPath $output) { throw 'The signed APK already exists. Move it to a safe place before trying again.' }
    $temporaryFile = Join-Path $folder ([guid]::NewGuid().ToString('N') + '.apk')
    Write-Host 'Signing locally, then checking the signature...'
    Invoke-AndroidSigner 'sign' $temporaryFile
    $newDigest = Invoke-AndroidSigner 'verify' $temporaryFile
    $oldApk = Join-Path $PSScriptRoot 'old.apk'
    if (Test-Path -LiteralPath $oldApk) {
        if (![IO.File]::Exists($oldApk)) { throw 'Expected old.apk to be an APK file.' }
        Write-Host 'Checking the original certificate from old.apk...'
        $oldDigest = Invoke-AndroidSigner 'verify' $oldApk
        if ($newDigest -ne $oldDigest) {
            throw 'Certificate mismatch with old.apk. Use the original signing key. Do not uninstall the old app.'
        }
        Write-Host 'Signing certificate matches old.apk.'
    } else {
        Write-Host 'No old.apk supplied. The original signing certificate could not be compared.'
    }
    [IO.File]::Move($temporaryFile, $output)
    $temporaryFile = $null
    Write-Host 'Signature verified. Copy this file to your phone:'
    Write-Host $output
    Write-Host 'An update requires the SAME signing certificate as the installed app.'
    Write-Host 'If Android reports a conflict, stop. Do not uninstall the old app.'
} catch {
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
} finally {
    if ($temporaryFile -and [IO.File]::Exists($temporaryFile)) {
        [IO.File]::Delete($temporaryFile)
    }
}
exit 0
