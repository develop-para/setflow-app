# Signs an unsigned Setflow AAB with the existing Windows Play upload key.
[CmdletBinding()]
param (
    [Parameter(Mandatory = $true)]
    [string]$InputAab,

    [Parameter(Mandatory = $true)]
    [string]$OutputAab,

    [string]$SigningDirectory = (Join-Path $env:LOCALAPPDATA 'Teampara/Setflow/play-signing')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$inputFile = Get-Item -LiteralPath $InputAab
$outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputAab)
if ($inputFile.PSIsContainer -or $inputFile.Extension -ne '.aab' -or
    [IO.Path]::GetExtension($outputPath) -ne '.aab') {
    throw 'Input and output must be AAB files.'
}
if (Test-Path -LiteralPath $outputPath) {
    throw 'The output already exists. Choose a new output path.'
}
$outputDirectory = [IO.Path]::GetDirectoryName($outputPath)
if (-not [IO.Directory]::Exists($outputDirectory)) {
    throw 'The output directory does not exist.'
}

$keystorePath = Join-Path $SigningDirectory 'setflow-upload.p12'
$passwordPath = Join-Path $SigningDirectory 'upload-password.dpapi'
if (-not (Test-Path -LiteralPath $keystorePath -PathType Leaf) -or
    -not (Test-Path -LiteralPath $passwordPath -PathType Leaf)) {
    throw 'The existing Setflow Play upload keystore or DPAPI password file is missing.'
}

$javaDirectories = @()
if ($env:JAVA_HOME) { $javaDirectories += Join-Path $env:JAVA_HOME 'bin' }
$pathJarsigner = Get-Command jarsigner.exe -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($pathJarsigner) { $javaDirectories += Split-Path -Parent $pathJarsigner.Source }
$javaDirectories += Join-Path $env:ProgramFiles 'Android/Android Studio/jbr/bin'
$jdkBin = $javaDirectories | Where-Object {
    (Test-Path -LiteralPath (Join-Path $_ 'jarsigner.exe') -PathType Leaf) -and
    (Test-Path -LiteralPath (Join-Path $_ 'keytool.exe') -PathType Leaf)
} | Select-Object -First 1
if (-not $jdkBin) {
    throw 'A JDK with jarsigner and keytool is required. Set JAVA_HOME to its installation.'
}
$jarsigner = Join-Path $jdkBin 'jarsigner.exe'
$keytool = Join-Path $jdkBin 'keytool.exe'
$englishOptions = '-J-Duser.language=en', '-J-Duser.country=US'

Add-Type -AssemblyName System.IO.Compression.FileSystem
$bundle = [IO.Compression.ZipFile]::OpenRead($inputFile.FullName)
try {
    if (-not $bundle.GetEntry('base/manifest/AndroidManifest.xml')) {
        throw 'The input is missing the base Android App Bundle manifest.'
    }
    if ($bundle.Entries.FullName -match '^META-INF/([^/]+\.(SF|RSA|DSA|EC)|SIG-[^/]+)$') {
        throw 'The input already contains a signature. Use the original unsigned AAB.'
    }
} finally {
    $bundle.Dispose()
}

function Invoke-SigningTool {
    param (
        [string]$Executable,
        [string[]]$ToolArguments,
        [string]$Failure
    )

    # Windows PowerShell can treat native warnings written to stderr as errors.
    $ErrorActionPreference = 'Continue'
    $toolOutput = & $Executable @ToolArguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw $Failure }
    return ($toolOutput -join [Environment]::NewLine)
}

# Play Console expects this upload certificate for com.teampara.setflow.
$expectedFingerprint = '78A0F1E4E6B13A11A980996A70C0495CD345DD215040B10568D2655960A47749'
$stagedPath = Join-Path $outputDirectory (([IO.Path]::GetRandomFileName()) + '.aab')
try {
    $passwordVariable = 'SETFLOW_PLAY_UPLOAD_PASSWORD_' + [Guid]::NewGuid().ToString('N')
    $password = $null
    $passwordPointer = [IntPtr]::Zero
    try {
        try {
            $encryptedPassword = (Get-Content -LiteralPath $passwordPath -Raw).Trim()
            $password = ConvertTo-SecureString -String $encryptedPassword
        } catch {
            throw 'Could not unlock the Play upload password as the current Windows user.'
        }
        $passwordPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($password)
        [Environment]::SetEnvironmentVariable(
            $passwordVariable,
            [Runtime.InteropServices.Marshal]::PtrToStringBSTR($passwordPointer),
            'Process'
        )
        $signingArguments = $englishOptions + @(
            '-keystore', $keystorePath, '-storetype', 'PKCS12',
            '-storepass:env', $passwordVariable, '-signedjar', $stagedPath,
            $inputFile.FullName, 'upload'
        )
        Invoke-SigningTool $jarsigner $signingArguments 'Play bundle signing failed.' | Out-Null
    } finally {
        [Environment]::SetEnvironmentVariable($passwordVariable, $null, 'Process')
        if ($passwordPointer -ne [IntPtr]::Zero) {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($passwordPointer)
        }
        if ($null -ne $password) { $password.Dispose() }
    }

    $verification = Invoke-SigningTool $jarsigner (
        $englishOptions + @('-verify', $stagedPath)
    ) 'The signed bundle failed JAR verification.'
    if ($verification -notmatch '(?m)^jar verified\.' -or $verification -match 'unsigned entries') {
        throw 'JAR verification did not confirm a fully signed bundle.'
    }
    $certificate = Invoke-SigningTool $keytool (
        $englishOptions + @('-printcert', '-jarfile', $stagedPath)
    ) 'Could not read the signed bundle certificate.'
    $fingerprints = [regex]::Matches($certificate, '(?m)^\s*SHA256:\s*([0-9A-Fa-f:]+)')
    if ($fingerprints.Count -ne 1 -or
        ($fingerprints[0].Groups[1].Value -replace ':', '') -ne $expectedFingerprint) {
        throw 'The bundle certificate does not match the Setflow Play upload key.'
    }

    [IO.File]::Move($stagedPath, $outputPath)
    Write-Output $outputPath
} finally {
    if (Test-Path -LiteralPath $stagedPath -PathType Leaf) {
        Remove-Item -LiteralPath $stagedPath
    }
}
