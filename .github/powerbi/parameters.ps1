# Gives Power Query parameters of the model open in Power BI Desktop other values: parameters.ps1 "name=value" ...
# through the Tabular Object Model that comes with the program. Windows PowerShell 5.1
$ErrorActionPreference = 'Stop'
try { Add-Type -Path 'C:\Program Files\Microsoft Power BI Desktop\bin\Microsoft.PowerBI.Tabular.dll' } catch { $null }   # optional types do not load; the model does
$ws = Join-Path $env:LOCALAPPDATA 'Microsoft\Power BI Desktop\AnalysisServicesWorkspaces'
$port = Get-ChildItem $ws -Recurse -Filter msmdsrv.port.txt | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$server = New-Object Microsoft.AnalysisServices.Tabular.Server
$server.Connect('Data Source=localhost:' + (Get-Content $port.FullName -Encoding Unicode).Trim())
$model = $server.Databases[0].Model
foreach ($a in $args) {
    $name, $value = $a -split '=', 2
    $e = $model.Expressions[$name]
    $e.Expression = $e.Expression -replace '^"[^"]*"', ('"' + $value + '"')
}
$null = $model.SaveChanges()
$server.Disconnect()
