[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Profile = (Join-Path $PSScriptRoot '../Wolvesville.Studio.json'),
    [string]$BackupDirectory = (Join-Path $PSScriptRoot '../Studio-backups')
)

$ErrorActionPreference = 'Stop'
$path = (Resolve-Path -LiteralPath $Profile).Path
$source = [IO.File]::ReadAllText($path)
$document = ConvertFrom-Json -InputObject $source -AsHashtable
$scenario = $document.scenario
$rules = @($scenario.rules | Where-Object { $_.name -eq 'Voting' })
if ($scenario.format -ne 'studio-compat-2' -or $rules.Count -ne 1) {
    throw 'Hồ sơ phải có đúng một luật Voting.'
}
$rule = $rules[0]
$hands = @($rule.conditions | Where-Object { $_.kind -eq 8 -and $_.region -like 'handvote*' })
if ($hands.Count -ne 1 -or $hands[0].region -notmatch '^handvote\*$') {
    throw 'Luật Voting cần một điều kiện dùng các vùng handvote1, handvote2…'
}
if ($rule.mode -eq 1 -and $rule.once -eq 0 -and $rule.conditions.Count -eq 2 -and $hands[0].value -eq 'hand-icon') {
    return
}
if (!$PSCmdlet.ShouldProcess($path, 'Đổi Voting sang ảnh ngón tay và sao lưu hồ sơ')) {
    return
}

$guard = [IO.File]::Open("$path.lock", 'OpenOrCreate', 'ReadWrite', 'None')
$temp = $null
try {
    if ([IO.File]::ReadAllText($path) -cne $source) { throw 'Hồ sơ vừa thay đổi. Đóng Studio và chạy lại.' }
    $rule.mode = 1
    $rule.once = 0
    $rule.conditions = @(
        @{ enabled = 1; gate = ''; kind = 6; region = ''; value = 'Voting > 0' },
        @{ enabled = 1; gate = ''; kind = 8; region = 'handvote*'; value = 'hand-icon' }
    )
    $document.revision = [int]$document.revision + 1
    $backupRoot = [IO.Directory]::CreateDirectory($BackupDirectory).FullName
    $backup = Join-Path $backupRoot ("Wolvesville-before-hand-icon-voting-{0}.json" -f [guid]::NewGuid().ToString('N'))
    [IO.File]::Copy($path, $backup, $false)
    $temp = "$path.$([guid]::NewGuid().ToString('N')).tmp"
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $document -Depth 100), [Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temp, $path, $true)
    Write-Output "Hồ sơ revision $($document.revision). Bản sao: $backup"
}
finally {
    $guard.Dispose()
    if ($temp -and [IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}
