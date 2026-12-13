# Runs DAX queries against the model that is open in Power BI Desktop (its local Analysis Services engine).
# dax.ps1 <queries.json: {name: query}> <answers.json: {name: [rows]}>   Windows PowerShell 5.1
param([string]$Queries, [string]$Answers)
$ErrorActionPreference = 'Stop'
try { Add-Type -Path 'C:\Program Files\Microsoft Power BI Desktop\bin\Microsoft.PowerBI.AdomdClient.dll' } catch { $null }   # optional types do not load; the client does
$ws = Join-Path $env:LOCALAPPDATA 'Microsoft\Power BI Desktop\AnalysisServicesWorkspaces'
$port = Get-ChildItem $ws -Recurse -Filter msmdsrv.port.txt | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$port = (Get-Content $port.FullName -Encoding Unicode).Trim()
$c = New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection("Data Source=localhost:$port")
$c.Open()
$in = Get-Content $Queries -Raw -Encoding UTF8 | ConvertFrom-Json
$out = [ordered]@{}
foreach ($q in $in.PSObject.Properties) {
    $cmd = $c.CreateCommand(); $cmd.CommandText = $q.Value; $cmd.CommandTimeout = 120
    $r = $cmd.ExecuteReader()
    $rows = New-Object System.Collections.ArrayList
    while ($r.Read()) {
        $row = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $r.FieldCount; $i++) {
            $v = $r.GetValue($i)
            if ($v -is [datetime]) { $v = $v.ToString('yyyy-MM-dd') } elseif ($v -is [decimal]) { $v = [double]$v }
            [void]$row.Add($v)
        }
        [void]$rows.Add($row)
    }
    $r.Close()
    $out[$q.Name] = $rows
}
$c.Close()
[System.IO.File]::WriteAllText($Answers, (ConvertTo-Json $out -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding $false))
