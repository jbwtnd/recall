$ErrorActionPreference="Stop"
cargo build --locked --release
if ($LASTEXITCODE) {throw "Rust build failed"}
New-Item -ItemType Directory -Force dist | Out-Null
Copy-Item target/release/recall.exe dist/recall-mcp.exe
$framework="$env:windir\Microsoft.NET\Framework64\v4.0.30319"
$speech=(Get-ChildItem "$env:windir\Microsoft.NET\assembly\GAC_MSIL\System.Speech" -Filter System.Speech.dll -Recurse | Select-Object -First 1).FullName
& "$framework\csc.exe" /target:winexe /platform:x64 /codepage:65001 /out:dist\Recall.exe /reference:$speech /reference:System.Web.Extensions.dll windows\Recall.cs
if ($LASTEXITCODE) {throw "Windows app build failed"}
Copy-Item README.md dist/
Compress-Archive -Force dist/* Recall-Windows-x64.zip
