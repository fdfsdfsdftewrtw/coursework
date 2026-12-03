param(
    [switch]$Demo,
    [string]$PgHost = '127.0.0.1',
    [int]$PgPort = 5432,
    [string]$PgUser = 'postgres'
)

. (Join-Path $PSScriptRoot 'toolchain.ps1')
$psql = Join-Path (Find-PostgreSql) 'bin/psql.exe'
$local = Join-Path $ProjectRoot '.local'
$null = New-Item -ItemType Directory -Force -Path $local
$profile = if ($Demo) { 'demo' } else { 'main' }
$connectionFile = Join-Path $local "$profile.pg"
$adminFile = Join-Path $local 'admin-password.txt'
if ($PgHost -notmatch '^[a-zA-Z0-9_.:-]+$' -or $PgPort -notin (1..65535)) {
    throw 'Укажите действительные адрес и порт PostgreSQL.'
}
if (Test-Path -LiteralPath $connectionFile) {
    throw "Профиль уже настроен в $connectionFile"
}

function New-Secret {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes)
}

$db = if ($Demo) { 'campus_timetable_demo' } else { 'campus_timetable' }
$appSecret = New-Secret
$psqlArguments = @('-X', '-h', $PgHost, '-p', $PgPort, '-U', $PgUser, '-d', 'postgres', '-v', 'ON_ERROR_STOP=1')
if (-not $env:PGPASSWORD -and -not $env:PGPASSFILE) {
    $secret = Read-Host "Пароль PostgreSQL пользователя $PgUser" -AsSecureString
    $env:PGPASSWORD = [System.Net.NetworkCredential]::new('', $secret).Password
    $temporaryPassword = $true
}
try {
    $exists = & $psql @psqlArguments -w -Atqc "SELECT EXISTS(SELECT FROM pg_roles WHERE rolname='$db') OR EXISTS(SELECT FROM pg_database WHERE datname='$db')"
    Check-NativeCommand 'Подключение к PostgreSQL не удалось'
    if ($exists -eq 't') { throw "Роль или база $db уже существует. Нужна строка подключения существующей установки." }

    "CREATE ROLE $db LOGIN PASSWORD '$appSecret';" | & $psql @psqlArguments -w -q
    Check-NativeCommand 'Не удалось создать роль'
    "CREATE DATABASE $db OWNER $db ENCODING 'UTF8' TEMPLATE template0;" | & $psql @psqlArguments -w -q
    if ($LASTEXITCODE -ne 0) {
        "DROP ROLE $db;" | & $psql @psqlArguments -w -q
        throw 'Не удалось создать базу'
    }

    $conninfo = "host='$PgHost' port=$PgPort dbname='$db' user='$db' password='$appSecret' connect_timeout=5"
    [IO.File]::WriteAllText($connectionFile, $conninfo)
    if (-not $Demo -and -not (Test-Path -LiteralPath $adminFile)) {
        [IO.File]::WriteAllText($adminFile, (New-Secret))
    }
    Write-Host "Подключение PostgreSQL настроено для базы $db."
} finally {
    if ($temporaryPassword) { Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue }
}
