param(
    [switch]$Demo,
    [switch]$OpenClients,
    [switch]$Background,
    [switch]$Stop,
    [ValidateRange(1, 65535)][int]$Port = 8080,
    [string]$BindAddress = '127.0.0.1'
)

. (Join-Path $PSScriptRoot 'toolchain.ps1')
$exe = Join-Path $ProjectRoot 'dist/server/timetable_server.exe'
if ($Stop) {
    $listeners = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    $stopped = $false
    foreach ($processId in ($listeners.OwningProcess | Sort-Object -Unique)) {
        $candidate = Get-Process -Id $processId -ErrorAction SilentlyContinue
        if ($candidate -and $candidate.Path -eq $exe) {
            Stop-Process -InputObject $candidate
            $stopped = $true
        }
    }
    if ($stopped) { Write-Host "Сервер проекта на порту $Port остановлен." }
    else { Write-Host "На порту $Port нет запущенного сервера этого проекта." }
    return
}
if (-not (Test-Path $exe)) { throw 'Сначала запустите scripts/build.ps1.' }
Use-ServerDlls
$local = Join-Path $ProjectRoot '.local'
$profile = if ($Demo) { 'demo' } else { 'main' }
$connection = Join-Path $local "$profile.pg"
$arguments = @('--host', $BindAddress, '--port', "$Port")
if (Test-Path -LiteralPath $connection) {
    $arguments += @('--db-file', $connection)
} elseif (-not $env:TIMETABLE_DB -and -not $env:PGDATABASE) {
    throw "Сначала настройте PostgreSQL через scripts/init-db.ps1 для профиля $profile."
}
if ($Demo) {
    if ($BindAddress -notin @('127.0.0.1', 'localhost', '::1')) {
        throw 'Демонстрационный режим доступен по локальному адресу.'
    }
    $arguments += '--demo'
} elseif (-not $env:TIMETABLE_ADMIN_PASSWORD) {
    $passwordFile = Join-Path $local 'admin-password.txt'
    if (-not (Test-Path $passwordFile)) {
        throw 'Укажите TIMETABLE_ADMIN_PASSWORD или настройте пароль через scripts/init-db.ps1.'
    }
    $arguments += @('--admin-password-file', $passwordFile)
}
if ($OpenClients -or $Background) {
    if ($BindAddress -ne '127.0.0.1') { throw 'Фоновый запуск из скрипта использует адрес 127.0.0.1.' }
    if ($OpenClients -and $Port -ne 8080) { throw 'Готовые клиенты подключаются к порту 8080.' }
    $clients = @(
        (Join-Path $ProjectRoot 'dist/admin/timetable_admin.exe'),
        (Join-Path $ProjectRoot 'dist/user/timetable_user.exe')
    )
    if ($OpenClients -and ($clients | Where-Object { -not (Test-Path -LiteralPath $_) })) {
        throw 'Сначала соберите Windows-клиенты через Build.cmd.'
    }
    if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) {
        throw "Порт $Port уже занят. Для остановки сервера проекта запустите scripts/start.ps1 -Stop."
    }
    $null = New-Item -ItemType Directory -Force -Path $local
    $quoted = ($arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $outLog = Join-Path $local "server-$Port.out.log"
    $errorLog = Join-Path $local "server-$Port.err.log"
    $process = Start-Process -FilePath $exe -ArgumentList $quoted -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errorLog
    $ready = $false
    try {
        for ($attempt = 0; $attempt -lt 20 -and -not $process.HasExited; $attempt++) {
            try {
                $health = Invoke-RestMethod "http://127.0.0.1:$Port/api/health" -TimeoutSec 1
                if ($health.status -eq 'ok' -and -not $process.HasExited) { $ready = $true; break }
            } catch { Start-Sleep -Milliseconds 350 }
        }
        if (-not $ready) { throw "Сервер не ответил. Проверьте $errorLog." }
        if ($OpenClients) {
            foreach ($client in $clients) { Start-Process -FilePath $client }
        }
        Write-Host "Сервер расписания запущен на 127.0.0.1:$Port."
        if (-not $Background) { $process.WaitForExit() }
    } finally {
        if ((-not $Background -or -not $ready) -and -not $process.HasExited) {
            Stop-Process -InputObject $process
        }
    }
} else {
    & $exe @arguments
    Check-NativeCommand 'Сервер завершился ошибкой'
}
