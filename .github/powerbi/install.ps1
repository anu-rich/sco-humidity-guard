# Installs Power BI Desktop on a Windows machine of GitHub Actions: Microsoft's own installer from download.microsoft.com,
# run only when its signature is valid and Microsoft's. ACCEPT_EULA=1 accepts the Power BI Desktop licence terms.
# it opens a debugging port of Power BI by policy: for throw-away machines only
if (-not $env:GITHUB_ACTIONS) { throw 'install.ps1 prepares a machine of GitHub Actions; on your own computer install Power BI Desktop from Microsoft.' }
$ErrorActionPreference = 'Stop'
$url = 'https://download.microsoft.com/download/8/8/0/880BCA75-79DD-466A-927D-1ABF1F5454B0/PBIDesktopSetup_x64.exe'
$setup = Join-Path $env:RUNNER_TEMP 'PBIDesktopSetup_x64.exe'
curl.exe -sSfL --retry 3 -o $setup $url
if ($LASTEXITCODE) { throw "download failed ($LASTEXITCODE)" }
$sig = Get-AuthenticodeSignature $setup
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw "signature: $($sig.Status) $($sig.SignerCertificate.Subject)" }
Write-Host "installer $((Get-Item $setup).VersionInfo.FileVersion), signed by $($sig.SignerCertificate.Subject)"
$p = Start-Process $setup -ArgumentList '-quiet', '-norestart', 'ACCEPT_EULA=1', 'DISABLE_UPDATE_NOTIFICATION=1', 'ENABLECXP=0', 'INSTALLDESKTOPSHORTCUT=0' -Wait -PassThru
if ($p.ExitCode) { throw "installer exit code $($p.ExitCode)" }
$exe = 'C:\Program Files\Microsoft Power BI Desktop\bin\PBIDesktop.exe'
Write-Host "Power BI Desktop $((Get-Item $exe).VersionInfo.ProductVersion)"

# No first-run form, no usage data.
$policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Microsoft Power BI Desktop'
New-Item $policy -Force | Out-Null
Set-ItemProperty $policy -Name EnableCustomerExperienceProgram -Type DWord -Value 0
Set-ItemProperty $policy -Name ShowLeadGenDialog -Type DWord -Value 0
# The report view is a WebView2 page; this documented WebView2 policy opens its DevTools port, so that the tests can click and read.
$webview = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge\WebView2\AdditionalBrowserArguments'
New-Item $webview -Force | Out-Null
Set-ItemProperty $webview -Name 'PBIDesktop.exe' -Type String -Value '--remote-debugging-port=9222 --remote-allow-origins=*'

Set-DisplayResolution -Width 1920 -Height 1080 -Force | Out-Null
(New-Object -ComObject Shell.Application).MinimizeAll()
