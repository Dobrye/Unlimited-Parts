param(
    [ValidateSet('All', 'Restore', 'Build', 'Test')]
    [string] $Step = 'All',

    [ValidateSet('Debug', 'Release')]
    [string] $Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$app = Join-Path $repo 'PartsUnlimited-aspnet45'
$solution = Join-Path $app 'PartsUnlimited.sln'
$websiteProject = Join-Path $app 'src\PartsUnlimitedWebsite\PartsUnlimitedWebsite.csproj'
$tests = Join-Path $app 'test\PartsUnlimited.UnitTests'
$testProject = Join-Path $tests 'PartsUnlimited.UnitTests.csproj'
$output = Join-Path $repo '.ci-output'

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere)) {
    throw 'Install Visual Studio Build Tools with Web Build Tools, .NET Framework 4.8 targeting pack and Testing tools core features.'
}

$vsInstall = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -property installationPath
if (-not $vsInstall) {
    throw 'Could not find a Visual Studio installation with MSBuild.'
}
$msbuild = Join-Path $vsInstall 'MSBuild\Current\Bin\MSBuild.exe'

if ($Step -in 'All', 'Restore') {
    & $msbuild $solution /t:Restore /p:RestorePackagesConfig=true /p:RestoreSources=https://api.nuget.org/v3/index.json /nologo
    if ($LASTEXITCODE -ne 0) { throw 'NuGet restore failed.' }
}

if ($Step -in 'All', 'Build') {
    $websiteOutput = Join-Path $output 'website'
    & $msbuild $testProject /t:Build "/p:Configuration=$Configuration" /m /nologo
    if ($LASTEXITCODE -ne 0) { throw 'ASP.NET or unit test compilation failed.' }

    & $msbuild $websiteProject /t:WebPublish "/p:Configuration=$Configuration" /p:WebPublishMethod=FileSystem "/p:PublishUrl=$websiteOutput" /p:DeleteExistingFiles=true /nologo
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $websiteOutput 'Web.config'))) {
        throw 'Website packaging failed.'
    }
}

if ($Step -in 'All', 'Test') {
    $vstest = Join-Path $vsInstall 'Common7\IDE\CommonExtensions\Microsoft\TestWindow\vstest.console.exe'
    if (-not (Test-Path -LiteralPath $vstest)) {
        throw 'Install the Visual Studio Testing tools core features component.'
    }

    $testBinary = Join-Path $tests "bin\$Configuration\PartsUnlimited.UnitTests.dll"
    $results = Join-Path $output 'test-results'
    $report = Join-Path $results 'unit-tests.trx'
    New-Item -ItemType Directory -Force -Path $results | Out-Null
    if (Test-Path -LiteralPath $report) { Remove-Item -LiteralPath $report }

    & $vstest $testBinary "/ResultsDirectory:$results" '/Logger:trx;LogFileName=unit-tests.trx'
    $testExit = $LASTEXITCODE
    if (-not (Test-Path -LiteralPath $report)) { throw 'VSTest did not write a TRX report.' }

    [xml] $testResults = Get-Content -LiteralPath $report -Raw
    $counts = $testResults.TestRun.ResultSummary.Counters
    if ($env:GITHUB_STEP_SUMMARY) {
        @(
            '## ASP.NET unit tests'
            ''
            "Total $($counts.total) | Passed $($counts.passed) | Failed $($counts.failed) | Skipped $($counts.notExecuted)"
        ) | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding utf8
    }
    if ($testExit -ne 0 -or [int] $counts.executed -eq 0) {
        throw 'Unit tests failed or no tests were executed.'
    }
}
