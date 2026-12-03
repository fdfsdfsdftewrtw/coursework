param(
    [switch]$ServerOnly,
    [switch]$ClientsOnly
)

. (Join-Path $PSScriptRoot 'toolchain.ps1')
if ($ServerOnly -and $ClientsOnly) { throw 'Выберите один режим сборки.' }

$dist = Join-Path $ProjectRoot 'dist'
$targets = @()
if (-not $ClientsOnly) { $targets += Join-Path $dist 'server/timetable_server.exe' }
if (-not $ServerOnly) {
    $targets += Join-Path $dist 'admin/timetable_admin.exe'
    $targets += Join-Path $dist 'user/timetable_user.exe'
}
foreach ($target in $targets) {
    $running = Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($target)) -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $target }
    if ($running) {
        throw "Перед пересборкой закройте $target. Сервер можно остановить через Stop Server.cmd."
    }
}
$null = New-Item -ItemType Directory -Force -Path $dist

if (-not $ClientsOnly) {
    $cmake = Find-CMake
    $orTools = Find-OrTools
    $postgres = Find-PostgreSql
    $serverBuild = Join-Path $ProjectRoot 'build/backend'
    & $cmake -S (Join-Path $ProjectRoot 'server') -B $serverBuild -A x64 "-DCMAKE_PREFIX_PATH=$orTools" "-DPostgreSQL_ROOT=$postgres"
    Check-NativeCommand 'Конфигурация CMake завершилась ошибкой'
    & $cmake --build $serverBuild --config Release --parallel 3
    Check-NativeCommand 'Сборка сервера завершилась ошибкой'
    Use-ServerDlls
    $ctest = Join-Path (Split-Path -Parent $cmake) 'ctest.exe'
    & $ctest --test-dir $serverBuild -C Release --output-on-failure
    Check-NativeCommand 'Тесты C++ завершились ошибкой'

    $serverDist = Join-Path $dist 'server'
    $null = New-Item -ItemType Directory -Force -Path $serverDist
    Copy-Item -LiteralPath (Join-Path $serverBuild 'Release/timetable_server.exe') -Destination $serverDist -Force
}

if (-not $ServerOnly) {
    $flutter = Find-Flutter
    foreach ($client in @('admin', 'user')) {
        Push-Location (Join-Path $ProjectRoot "clients/$client")
        try {
            & $flutter build windows --release
            Check-NativeCommand "Сборка Windows завершилась ошибкой для $client"
            $source = (Resolve-Path 'build/windows/x64/runner/Release').Path
            $target = Join-Path $dist $client
            $null = New-Item -ItemType Directory -Force -Path $target
            Copy-Item -Path (Join-Path $source '*') -Destination $target -Recurse -Force
        } finally {
            Pop-Location
        }
    }
}
Write-Host "Готовые сборки находятся в $dist."
