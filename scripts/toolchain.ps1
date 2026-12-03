$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ToolsPath = Join-Path $ProjectRoot '.tools'

function Find-PostgreSql {
    if ($env:PostgreSQL_ROOT) { return $env:PostgreSQL_ROOT }
    $install = Get-ChildItem (Join-Path $env:ProgramFiles 'PostgreSQL') -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'bin/psql.exe') } |
        Sort-Object { [int]$_.Name } -Descending | Select-Object -First 1
    if ($install) { return $install.FullName }
    throw 'Укажите каталог PostgreSQL через PostgreSQL_ROOT.'
}

function Find-CMake {
    $cmake = Get-Command cmake.exe -ErrorAction SilentlyContinue
    if ($cmake) { return $cmake.Source }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (Test-Path $vswhere) {
        $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($vs) {
            $bundled = Join-Path $vs 'Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe'
            if (Test-Path $bundled) { return $bundled }
        }
    }
    throw 'Установите CMake и инструменты C++ для Visual Studio.'
}

function Find-Flutter {
    $local = Join-Path $ToolsPath 'flutter/bin/flutter.bat'
    if (Test-Path $local) { return $local }
    $flutter = Get-Command flutter.bat -ErrorAction SilentlyContinue
    if ($flutter) { return $flutter.Source }
    throw 'Установите Flutter SDK или клонируйте Flutter stable в .tools/flutter.'
}

function Find-OrTools {
    if ($env:ortools_ROOT) { return $env:ortools_ROOT }
    $bundled = Join-Path $ToolsPath 'or-tools_x64_VisualStudio2022_cpp_v9.15.6755'
    if (Test-Path $bundled) { return $bundled }
    throw 'Распакуйте OR-Tools C++ 9.15 для Windows в .tools или укажите ortools_ROOT.'
}

function Use-ServerDlls {
    $env:Path = (Join-Path (Find-OrTools) 'bin') + ';' +
        (Join-Path (Find-PostgreSql) 'bin') + ';' + $env:Path
}

function Check-NativeCommand([string]$description) {
    if ($LASTEXITCODE -ne 0) { throw "$description (код $LASTEXITCODE)" }
}
