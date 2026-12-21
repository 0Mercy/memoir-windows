$ErrorActionPreference = 'Stop'
Set-Location (Split-Path -Parent $PSScriptRoot)
$release = 'build/windows/x64/runner/Release'
if (!(Test-Path "$release/secure_memo_app.exe")) { throw 'Build the Windows x64 Release first.' }
$version = (Select-String -Path pubspec.yaml -Pattern '^version:\s+([0-9]+\.[0-9]+\.[0-9]+)').Matches[0].Groups[1].Value
$compiler = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Visual C++ tools not found.' }
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory |
    Sort-Object FullName -Descending | Select-Object -First 1
if (!$crt) { throw 'Visual C++ runtime not found.' }
foreach ($dll in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') {
    Copy-Item (Join-Path $crt.FullName $dll) $release
}
$translation = 'build/ChineseSimplified.isl'
Invoke-WebRequest 'https://raw.githubusercontent.com/jrsoftware/issrc/is-6_7_1/Files/Languages/Unofficial/ChineseSimplified.isl' -OutFile $translation
if ((Get-FileHash $translation).Hash -ne '7d544b9bb1d142cfa11f2e5d3cc8abe2e55f8e066c5124e3772675aa236e1278') {
    throw 'Unexpected installer translation checksum.'
}
& $compiler /Qp "/DMemoirVersion=$version" tool/memoir.iss
if ($LASTEXITCODE) { throw 'Installer compilation failed.' }
$name = "Memoir-Setup-$version-x64.exe"
$exe = Get-Item "build/installer/$name"
$hash = (Get-FileHash $exe.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $name" | Set-Content -Encoding ascii "$($exe.FullName).sha256"
Write-Host "SHA256 $hash"
