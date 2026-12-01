#Requires -Version 7.0
param(
  [Parameter(Mandatory)]
  [string]$RunDirectory
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Use a native Windows runner.' }
if (Test-Path -LiteralPath $RunDirectory) { throw 'Choose a new run directory.' }

$manifest = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'windows-closeout-manifest.json') | ConvertFrom-Json -AsHashtable
$archive = Join-Path $PSScriptRoot $manifest.archiveName
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash -ne $manifest.archiveSha256) { throw 'Source archive hash differs.' }

$run = New-Item -ItemType Directory -Path $RunDirectory
$source = New-Item -ItemType Directory -Path (Join-Path $run.FullName 'source')
& tar.exe -xzf $archive -C $source.FullName
if ($LASTEXITCODE -ne 0) { throw 'Source extraction failed.' }
foreach ($entry in $manifest.sourceSha256ByPath.GetEnumerator()) {
  $file = Join-Path $source.FullName $entry.Key
  if ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -ne $entry.Value) { throw "Source file hash differs: $($entry.Key)" }
}
$runtime = & node.exe -p 'JSON.stringify({platform:process.platform,arch:process.arch,node:process.version})' | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $runtime.platform -ne 'win32') { throw 'Expected native Windows Node.' }

Push-Location -LiteralPath $source.FullName
try {
  & npm.cmd ci 2>&1 | Tee-Object -FilePath (Join-Path $run.FullName 'install.log') | Out-Host
  if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed. See install.log.' }
  $cases = $manifest.windowsCases
  $files = @($cases.source | Sort-Object -Unique)
  $pattern = '^(?:' + (($cases.name | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')$'
  $tap = Join-Path $run.FullName 'windows-native.tap'
  & node.exe --test --test-concurrency=2 --test-timeout=120000 --test-reporter=tap "--test-name-pattern=$pattern" @files 2>&1 |
    Tee-Object -FilePath $tap | Out-Host
  $exitCode = $LASTEXITCODE

  $rows = @(Get-Content -LiteralPath $tap | ForEach-Object {
    $row = [regex]::Match($_, '^\s*(ok|not ok) \d+ - (.*?)(?: # (SKIP|TODO)(?: .*)?)?$')
    if ($row.Success) {
      [pscustomobject]@{ name = $row.Groups[2].Value; outcome = $row.Groups[1].Value; directive = $row.Groups[3].Value }
    }
  })
  $casesResult = @($cases | ForEach-Object {
    $name = $_.name
    $test = @($rows | Where-Object { $_.name -ceq $name })
    $verdict = if ($test.Count -ne 1) { 'missing-or-duplicate' }
      elseif ($test[0].directive) { $test[0].directive.ToLowerInvariant() }
      elseif ($test[0].outcome -eq 'ok') { 'pass' }
      else { 'fail' }
    [pscustomobject]@{ name = $name; verdict = $verdict }
  })
  $passed = @($casesResult | Where-Object verdict -eq 'pass').Count
  [ordered]@{
    archiveSha256 = $manifest.archiveSha256
    baseline = $manifest.baseCommit
    runtime = $runtime
    npmVersion = (& npm.cmd --version)
    testExitCode = $exitCode
    passed = $passed
    cases = $casesResult
  } | ConvertTo-Json -Depth 6 | Set-Content -Encoding utf8 (Join-Path $run.FullName 'windows-native-result.json')
  if ($exitCode -ne 0 -or $passed -ne $cases.Count) { throw "Native Windows evidence incomplete: $passed of $($cases.Count) passed." }
} finally {
  Pop-Location
}
