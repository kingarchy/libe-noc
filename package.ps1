param([string]$Bin,[string]$Sdk,[string]$Version)
$ErrorActionPreference = 'Stop'
$stage = "staging-$([guid]::NewGuid())"
New-Item -ItemType Directory $stage | Out-Null
foreach ($file in 'LIBE-NOC.exe','Microsoft.Web.WebView2.Core.dll','Microsoft.Web.WebView2.WinForms.dll') {
    Copy-Item "$Bin/$file" $stage
}
if (Test-Path "$Bin/LIBE-NOC.exe.config") { Copy-Item "$Bin/LIBE-NOC.exe.config" $stage }
Copy-Item "$Sdk/build/native/x64/WebView2Loader.dll" $stage
Copy-Item "$Sdk/LICENSE.txt" "$stage/WebView2-LICENSE.txt"
Copy-Item "$Sdk/NOTICE.txt" "$stage/WebView2-NOTICE.txt"
Copy-Item LICENSE,README.md,CHANGELOG.md $stage
New-Item -ItemType Directory "$stage/macOS" | Out-Null
Copy-Item macOS/README.md "$stage/macOS" -ErrorAction Stop
# Only ship the documented, static preview assets.
$docs = Join-Path $stage 'docs'
New-Item -ItemType Directory $docs | Out-Null
foreach ($file in 'README.en.md','architecture.md','banner.svg','banner-light.svg','demo.gif','index.html','site.css','site.js') {
    Copy-Item "docs/$file" $docs -ErrorAction Stop
}
foreach ($variant in 'ru-dark','ru-light','en-dark','en-light') {
    $out = Join-Path $docs "shots/$variant"
    New-Item -ItemType Directory -Force $out | Out-Null
    foreach ($shot in 'explorer','node','filtered','detective','blackbox','mac') {
        Copy-Item "docs/shots/$variant/$shot.png" $out -ErrorAction Stop
    }
}
$zip = "LIBE-NOC-$Version-win-x64.zip"
Compress-Archive "$stage/*" $zip -Force
"$((Get-FileHash $zip).Hash)  $zip" | Set-Content "$zip.sha256" -Encoding ascii
