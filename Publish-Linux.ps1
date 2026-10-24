[CmdletBinding()]
param(
    [string]$SourceRoot,
    [string]$BrokerRoot,
    [string]$LedgerRoot,
    [switch]$SkipService,
    [switch]$SkipUtilities
)

$ErrorActionPreference = 'Stop'
if (!$SourceRoot) { $SourceRoot = Join-Path $PSScriptRoot '..\IoTGateway' }
$SourceRoot = (Resolve-Path $SourceRoot).Path
$dotnetCommand = Get-Command dotnet -ErrorAction SilentlyContinue
if ($dotnetCommand) {
    $dotnetPath = $dotnetCommand.Source
} else {
    $dotnetPath = if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'dotnet\dotnet.exe' } else { $null }
    if (!$dotnetPath -or !(Test-Path $dotnetPath)) { throw 'The .NET SDK is required to publish the Docker inputs.' }
}
if (!$BrokerRoot) { $BrokerRoot = Join-Path $PSScriptRoot '..\iotbroker' }
if (!$LedgerRoot) { $LedgerRoot = Join-Path $PSScriptRoot '..\neuro-ledger' }
$BrokerRoot = (Resolve-Path $BrokerRoot).Path
$LedgerRoot = (Resolve-Path $LedgerRoot).Path
$buildTargets = Join-Path $PSScriptRoot 'Docker.Build.targets'
$dockerfile = Get-Content (Join-Path $PSScriptRoot 'Dockerfile') -Raw
$utilities = [regex]::Matches($dockerfile, 'IoTGateway/Utilities/([^/]+)/bin/Release/PublishOutputLinux') |
    ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique

function Invoke-Dotnet([string[]]$Arguments) {
    # Start-Process also works when Windows PowerShell is launched from WSL.
    if ($env:OS -eq 'Windows_NT') {
        $quoted = $Arguments | ForEach-Object { '"' + $_.Replace('"', '\"') + '"' }
        $process = Start-Process -FilePath $dotnetPath -ArgumentList ($quoted -join ' ') -NoNewWindow -PassThru
        # Wait only for this invocation, not reusable MSBuild worker processes.
        $processHandle = $process.Handle
        $process.WaitForExit()
        $exitCode = $process.ExitCode
    } else {
        & $dotnetPath @Arguments
        $exitCode = $LASTEXITCODE
    }
    if ($exitCode -ne 0) { throw "dotnet $($Arguments[0]) failed with exit code $exitCode" }
}

function Publish-Project([string]$ProjectDirectory, [string]$Name, [string]$Output) {
    $project = Join-Path $ProjectDirectory "$Name.csproj"
    if (!(Test-Path $project)) { throw "Project not found: $project" }
    Write-Host "Publishing $Name for linux-x64..."
    Invoke-Dotnet @('publish', $project, '-c', 'Release', '-r', 'linux-x64', '--self-contained', 'true', '-o', $Output, '-v', 'minimal', "-p:DirectoryBuildTargetsPath=$buildTargets")
}

$serviceDirectory = Join-Path $SourceRoot 'Waher.IoTGateway.Svc'
$serviceOutput = Join-Path $serviceDirectory 'bin\Release\PublishOutputLinux'
if (!$SkipService) {
    Publish-Project $serviceDirectory 'Waher.IoTGateway.Svc' $serviceOutput
}

if (!$SkipUtilities) {
    foreach ($utility in $utilities) {
        $directory = Join-Path $SourceRoot "Utilities\$utility"
        Publish-Project $directory $utility (Join-Path $directory 'bin\Release\PublishOutputLinux\linux-x64')
    }
}

# Build the modules and all their project dependencies without installing into
# the developer's gateway or temporarily replacing checked-out source files.
foreach ($project in @(
    (Join-Path $LedgerRoot 'Waher.Service.NeuroLedger/Waher.Service.NeuroLedger.csproj'),
    (Join-Path $BrokerRoot 'Waher.Service.IoTBroker/Waher.Service.IoTBroker.csproj'),
    (Join-Path $BrokerRoot 'Themes/TAG.Theme.Light/TAG.Theme.Light.csproj')
)) {
    if (!(Test-Path $project)) { throw "Project not found: $project" }
    Write-Host "Building $project..."
    Invoke-Dotnet @('build', $project, '-c', 'Release', '-v', 'minimal', "-p:DirectoryBuildTargetsPath=$buildTargets")
}

$required = @('Waher.IoTGateway.Svc', 'Waher.IoTGateway.Svc.Linux.manifest', 'Gateway.config',
    'Default', 'Graphics', 'Highlight', 'Language', 'Reports', 'Root', 'Transforms')
foreach ($entry in $required) {
    if (!(Test-Path (Join-Path $serviceOutput $entry))) {
        throw "Required gateway publish artifact missing: $entry"
    }
}
foreach ($utility in $utilities) {
    $executable = Join-Path $SourceRoot "Utilities\$utility\bin\Release\PublishOutputLinux\linux-x64\$utility"
    if (!(Test-Path $executable)) { throw "Required utility executable missing: $executable" }
}
# Validate every module input needed by the Dockerfile.
$moduleInputs = @(
    (Join-Path $BrokerRoot 'Waher.Neuron.Setup.Windows/Gateway.config'),
    (Join-Path $BrokerRoot 'Waher.Service.IoTBroker/bin/Release/netstandard2.1/Waher.Service.IoTBroker.dll'),
    (Join-Path $BrokerRoot 'Waher.Service.IoTBroker/bin/Release/netstandard2.1/Waher.Service.IoTBroker.Linux.manifest'),
    (Join-Path $BrokerRoot 'Themes/TAG.Theme.Light/bin/Release/netstandard2.0/TAG.Theme.Light.manifest'),
    (Join-Path $BrokerRoot 'Themes/TAG.Theme.Light/bin/Release/netstandard2.0/Root/Themes/TagLight/TagLight.xml'),
    (Join-Path $BrokerRoot 'Themes/TAG.Theme.Light/bin/Release/netstandard2.0/Root/Themes/TagLight/TagLight.cssx'),
    (Join-Path $BrokerRoot 'Themes/TAG.Theme.Light/bin/Release/netstandard2.0/Root/Themes/TagLight/TagLight.png'),
    (Join-Path $LedgerRoot 'Waher.Service.NeuroLedger/bin/Release/netstandard2.1/Waher.Service.NeuroLedger.dll'),
    (Join-Path $LedgerRoot 'Waher.Service.NeuroLedger/bin/Release/netstandard2.1/Waher.Service.NeuroLedger.manifest')
)
foreach ($entry in $moduleInputs) {
    if (!(Test-Path $entry)) {
        throw "Required module build artifact missing: $entry"
    }
}
Write-Host "Gateway and $($utilities.Count) utility publish outputs verified; built Broker, NeuroLedger and TagLight. Docker inputs are ready."
