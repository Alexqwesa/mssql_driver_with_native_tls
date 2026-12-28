# Run in an x64 Visual Studio developer shell with native Windows Perl.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$digest, $archive = (Get-Content "$root/native/openssl.sha256" -Raw).Trim() -split '\s+'
if ($archive -notmatch '^openssl-\d+\.\d+\.\d+\.tar\.gz$') { throw 'Invalid OpenSSL pin' }
$tag = $archive -replace '\.tar\.gz$', ''
$work = New-Item -ItemType Directory -Force -Path "$root/build/openssl-windows"
$prefix = Join-Path $work 'install'
$source = Join-Path $work $archive
if (-not (Test-Path -LiteralPath $source)) {
    Invoke-WebRequest "https://github.com/openssl/openssl/releases/download/$tag/$archive" -OutFile $source
}
if ((Get-FileHash $source -Algorithm SHA256).Hash -ne $digest) { throw 'OpenSSL digest mismatch' }
$tree = New-Item -ItemType Directory -Path (Join-Path $work ([guid]::NewGuid()))
tar -xf $source -C $tree
if ($LASTEXITCODE) { throw 'Cannot unpack OpenSSL' }
Push-Location (Join-Path $tree $tag)
try {
    $options = @()
    if (-not (Get-Command nasm -ErrorAction SilentlyContinue)) { $options += 'no-asm' }
    perl Configure VC-WIN64A no-shared no-tests @options no-apps no-module --prefix="$prefix" --libdir=lib
    if ($LASTEXITCODE) { throw 'OpenSSL configuration failed' }
    nmake /NOLOGO install_sw
    if ($LASTEXITCODE) { throw 'OpenSSL build failed' }
} finally {
    Pop-Location
}
$env:OPENSSL_ROOT_DIR = $prefix
if ($env:GITHUB_ENV) {
    "OPENSSL_ROOT_DIR=$($prefix.Replace('\','/'))" | Out-File $env:GITHUB_ENV -Append -Encoding utf8
}
