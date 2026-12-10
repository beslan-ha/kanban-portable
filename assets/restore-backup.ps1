# Восстановление базы Kanban из копии в папке backups.
# Нужен, когда приложение не открывается: скрипт сам закрывать его не станет,
# но проверит, что оно не запущено, сохранит текущую базу и положит на её место копию.
#
# Примеры:
#   restore-backup.ps1                       — выбрать копию из списка
#   restore-backup.ps1 -Backup kanban-20261210-024006.db -StartApp
param(
    [string]$Backup,   # имя файла копии из backups\, например kanban-20261210-024006.db
    [switch]$StartApp, # запустить Kanban сразу после восстановления
    [switch]$Force     # без вопросов подтверждения (для автоматического запуска)
)

$ErrorActionPreference = 'Stop'

$dir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe  = Join-Path $dir 'Kanban.exe'
$db   = Join-Path $dir 'kanban.db'
$bdir = Join-Path $dir 'backups'

function Fail($text) {
    Write-Host ''
    Write-Host $text -ForegroundColor Red
    exit 1
}

function Get-AppProcess {
    Get-Process -Name 'Kanban' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and ($_.Path -ieq $exe) }
}

if (-not (Test-Path -LiteralPath $exe)) {
    Fail 'Kanban.exe не найден рядом с этим скриптом — положите скрипт в папку программы.'
}
if (-not (Test-Path -LiteralPath $bdir)) {
    Fail 'Папка backups не найдена: восстанавливать не из чего.'
}

# Пока приложение запущено, база занята и заменять её нельзя.
$run = Get-AppProcess
$tries = 0
while ($run -and $tries -lt 10) {
    Write-Host ''
    Write-Host 'Kanban сейчас запущен — база занята.' -ForegroundColor Yellow
    Write-Host 'Закройте его: значок в трее -> «Выход», затем нажмите Enter.'
    [void](Read-Host 'Нажмите Enter, когда Kanban закроется (Ctrl+C — отмена)')
    Start-Sleep -Milliseconds 500
    $run = Get-AppProcess
    $tries++
}
if ($run) { Fail 'Kanban всё ещё запущен. Закройте его и запустите скрипт снова.' }

$copies = @(Get-ChildItem -LiteralPath $bdir -Filter 'kanban-*.db' -File |
    Sort-Object LastWriteTime -Descending)
if ($copies.Count -eq 0) { Fail 'В папке backups нет файлов kanban-*.db.' }

if ($Backup) {
    $name = [System.IO.Path]::GetFileName($Backup)
    $chosen = $copies | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if (-not $chosen) { Fail "Копия «$name» не найдена в backups." }
} else {
    Write-Host ''
    Write-Host 'Доступные копии (новые сверху):' -ForegroundColor Cyan
    $i = 0
    foreach ($c in $copies) {
        $i++
        Write-Host ('{0,3}. {1,-34} {2,6} КБ   {3:dd.MM.yyyy HH:mm}' -f $i, $c.Name,
            [math]::Round($c.Length / 1KB), $c.LastWriteTime)
    }
    Write-Host ''
    $answer = Read-Host 'Номер копии для восстановления (Enter — отмена)'
    if ([string]::IsNullOrWhiteSpace($answer)) { Write-Host 'Отменено.' -ForegroundColor Yellow; exit 0 }

    $n = 0
    if (-not [int]::TryParse($answer.Trim(), [ref]$n) -or $n -lt 1 -or $n -gt $copies.Count) {
        Fail 'Нет такого номера.'
    }
    $chosen = $copies[$n - 1]
}

# Быстрая проверка, что это действительно база SQLite.
$head = New-Object byte[] 16
$fs = [System.IO.File]::OpenRead($chosen.FullName)
try { [void]$fs.Read($head, 0, 16) } finally { $fs.Dispose() }
if ([System.Text.Encoding]::ASCII.GetString($head, 0, 15) -ne 'SQLite format 3') {
    Fail "Файл «$($chosen.Name)» не похож на базу SQLite."
}

Write-Host ''
Write-Host "Выбрана копия: $($chosen.Name) ($($chosen.LastWriteTime.ToString('dd.MM.yyyy HH:mm')))" -ForegroundColor Cyan
if (Test-Path -LiteralPath $db) {
    Write-Host 'Текущая база будет сохранена в backups\kanban-before-restore-<дата>.db'
}
if (-not $Force) {
    $ok = Read-Host 'Продолжить? (y/N)'
    if ($ok -notmatch '^(y|Y|д|Д)') { Write-Host 'Отменено.' -ForegroundColor Yellow; exit 0 }
}

$run = Get-AppProcess
if ($run) { Fail 'Kanban запустился заново — закройте его и повторите.' }

if (Test-Path -LiteralPath $db) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $safe = Join-Path $bdir "kanban-before-restore-$stamp.db"
    Copy-Item -LiteralPath $db -Destination $safe -Force
    Write-Host "Текущая база сохранена: backups\$([System.IO.Path]::GetFileName($safe))" -ForegroundColor Green
}

Copy-Item -LiteralPath $chosen.FullName -Destination $db -Force

# Журналы от прежней базы нельзя оставлять: SQLite может попытаться «откатить» ими новый файл.
foreach ($suffix in @('-journal', '-wal', '-shm')) {
    $j = "$db$suffix"
    if (Test-Path -LiteralPath $j) { Remove-Item -LiteralPath $j -Force -ErrorAction SilentlyContinue }
}

Write-Host "База восстановлена из $($chosen.Name)." -ForegroundColor Green

$start = $StartApp
if (-not $PSBoundParameters.ContainsKey('StartApp') -and -not $Force) {
    $answer = Read-Host 'Запустить Kanban сейчас? (Y/n)'
    $start = ($answer -notmatch '^(n|N|н|Н)$')
}

if ($start) {
    Start-Process -FilePath $exe -WorkingDirectory $dir
    Write-Host 'Kanban запущен.' -ForegroundColor Green
} else {
    Write-Host 'Запустите Kanban.exe вручную.'
}
