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
if ($scenario.format -ne 'studio-compat-2' -or !$scenario.regions.Contains('chat-input')) {
    throw 'Cần hồ sơ Studio v2 đã có vùng chat-input.'
}
$chat = @($scenario.rules | Where-Object { $_.name -eq 'Chat' })
$group = @($scenario.groups | Where-Object { $_.name -eq 'Game' })
if ($chat.Count -ne 1 -or $group.Count -ne 1) {
    throw 'Hồ sơ cần đúng một luật Chat và một nhóm Game.'
}
if (!$PSCmdlet.ShouldProcess($path, 'Cập nhật luật Chat và lưu bản sao hồ sơ')) {
    return
}

$guard = [IO.File]::Open("$path.lock", 'OpenOrCreate', 'ReadWrite', 'None')
$temp = $null
try {
    if ([IO.File]::ReadAllText($path) -cne $source) { throw 'Hồ sơ vừa thay đổi. Đóng Studio và chạy lại.' }
    $rule = $chat[0]
    $rule.group = 'Game'
    $rule.action = 4
    $rule.target = 'auto'
    $rule.after = ''
    $rule.enabled = 1
    $rule.once = 1
    $rule.mode = 1
    $rule.conditions = @(@{ enabled = 1; gate = ''; kind = 6; region = ''; value = 'Discussion' })
    $block = 'block-a41e6786925c46838294513c653d7801'
    $rule.program = @{ stacks = @(@{
        id = "stack-$block"
        position = @{ x = 24; y = 24 }
        blocks = @(@{ id = $block; type = 'wolfChat'; inputs = @('chat-input', 'couple.png', 'ingame-role.png') })
    }) }

    $mRule = $scenario.rules | Where-Object { $_.name -eq 'Bấm M khi làm Sói' } | Select-Object -First 1
    foreach ($stack in $mRule.program.stacks) {
        foreach ($node in $stack.blocks) {
            if ($node.type -eq 'key' -and $node.inputs[0] -eq 'M' -and $node.inputs[1] -eq 'chat-input') {
                $node.inputs[2] = 'enter'
            }
        }
    }
    $document.revision = [int]$document.revision + 1
    $backupRoot = [IO.Directory]::CreateDirectory($BackupDirectory).FullName
    $backup = Join-Path $backupRoot ("Wolvesville-before-wolf-chat-{0}.json" -f [guid]::NewGuid().ToString('N'))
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
