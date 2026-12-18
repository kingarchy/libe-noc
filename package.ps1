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
$zip = "LIBE-NOC-$Version-win-x64.zip"
Compress-Archive "$stage/*" $zip -Force
"$((Get-FileHash $zip).Hash)  $zip" | Set-Content "$zip.sha256" -Encoding ascii
