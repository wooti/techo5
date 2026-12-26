<#
Builds TECHO5's two images for one Mi Smart Clock on Windows, with WSLC.
  .\build.ps1 -Backup C:\path\to\that-clocks-backup
The images hold that clock's own kernel and Wi-Fi files, so each clock needs its own backup and build.
They go to bin\<backup folder's name>\ in this repository.
The version is above any real release on purpose: an official update has no support for this clock.
#>
param(
    [Parameter(Mandatory)][string]$Backup,
    [string]$Version = 'v99.0.0'
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..\..\..\..").Path
$Backup = (Resolve-Path $Backup).Path
foreach ($f in 'boot.raw.img', 'super.raw.img', 'SHA256SUMS') {
    if (-not (Test-Path "$Backup\$f")) { throw "$Backup has no $f. Make the backup with backup.py first." }
}
if (git -C $repo status --porcelain --untracked-files=no) {
    Write-Warning 'There are uncommitted changes. The build uses the last commit, so they are NOT included.'
}
$out = "$repo\bin\$(Split-Path $Backup -Leaf)"
New-Item -ItemType Directory -Force $out | Out-Null
$log = "$out\build.log"
Write-Host "Building $Version (a few minutes; log in $log)"
wslc build -t techo5-x04g-build "$repo\tools\linux\x04g" *> $log
if ($LASTEXITCODE) { Get-Content $log -Tail 20; throw 'Making the build container failed.' }
wslc run --rm -e "VERSION=$Version" -v "${repo}:/src:ro" -v "${Backup}:/backup:ro" -v "${out}:/out" techo5-x04g-build bash /src/tools/linux/x04g/wslc/build.sh *>> $log
if ($LASTEXITCODE) { Get-Content $log -Tail 30; throw "The build failed. The whole log is in $log" }
Get-Content $log -Tail 1
Write-Host "Images: $out"
