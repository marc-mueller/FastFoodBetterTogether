param (
    [string]$version = "local",
    [string]$registry = "fastfood",
    [ValidateSet('off', 'read', 'write')][string]$CacheMode = 'off',
    [string]$CacheRepository = ''
)
$ErrorActionPreference = 'Stop'
# Retained filename for compatibility. This helper builds/loads locally; it never pushes.
$repo = Split-Path $PSScriptRoot -Parent
$images = Get-Content "$PSScriptRoot/build/images.json" -Raw | ConvertFrom-Json -AsHashtable
foreach ($image in $images.Keys | Sort-Object) {
    $env:FASTFOOD_CACHE_MODE = $CacheMode
    $env:FASTFOOD_CACHE_REF = if ($CacheRepository) { "${CacheRepository}:${image}-linux-amd64-dotnet11-node26" } else { '' }
    bash "$repo/pipelines/scripts/build-local.sh" $image
    if ($LASTEXITCODE -ne 0) { throw "Container build/evidence gate failed for $image" }
    docker tag "fastfood/${image}:local" "${registry}/${image}:${version}"
    if ($LASTEXITCODE -ne 0) { throw "Local tag failed for $image" }
}
