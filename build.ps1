# Проверяет ядро, собирает WebAssembly и кладёт его к прототипу.
$ErrorActionPreference = 'Stop'
if (Test-Path 'D:\Rust\cargo\bin') {
    $env:RUSTUP_HOME = 'D:\Rust\rustup'
    $env:CARGO_HOME = 'D:\Rust\cargo'
    $env:Path = "D:\Rust\cargo\bin;$env:Path"
}
Push-Location "$PSScriptRoot\core"
try {
    cargo test
    if ($LASTEXITCODE) { throw 'Тесты ядра не прошли' }
    cargo build --release --target wasm32-unknown-unknown
    if ($LASTEXITCODE) { throw 'Ядро не собралось' }
    Copy-Item target\wasm32-unknown-unknown\release\shtil.wasm ..\web\shtil.wasm
} finally { Pop-Location }
Write-Host 'Готово: web\shtil.wasm'
