$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot

function Invoke-Npm {
    param([string[]]$NpmArguments)
    & npm.cmd @NpmArguments
    if ($LASTEXITCODE -ne 0) { throw "npm failed: $($NpmArguments -join ' ')" }
}

try {
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        throw 'Install Node.js 22.13+ or 24+ and reopen PowerShell.'
    }
    $dockerCommand = Get-Command docker -ErrorAction SilentlyContinue
    $dockerExecutable = if ($dockerCommand) { $dockerCommand.Source } else {
        @(
            (Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop\resources\bin\docker.exe'),
            (Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin\docker.exe')
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    }
    if (-not $dockerExecutable) {
        throw 'Install Docker Desktop from https://www.docker.com/products/docker-desktop/ and start it first.'
    }
    if (-not (Test-Path -LiteralPath $dockerExecutable)) {
        throw 'Install Docker Desktop from https://www.docker.com/products/docker-desktop/ and start it first.'
    }
    & $dockerExecutable info --format '{{.ServerVersion}}'
    if ($LASTEXITCODE -ne 0) { throw 'Start Docker Desktop, wait until its engine is running, and retry.' }
    if (-not (Test-Path -LiteralPath '.env')) { throw 'The local .env file is missing.' }

    if (-not (Test-Path -LiteralPath 'node_modules/.rehabmatch-install-complete')) {
        Invoke-Npm -NpmArguments @('ci')
        Set-Content -LiteralPath 'node_modules/.rehabmatch-install-complete' -Value 'ok'
    }

    & $dockerExecutable compose up -d --wait
    if ($LASTEXITCODE -ne 0) { throw 'PostgreSQL failed to start. Check Docker and port 5432.' }
    Invoke-Npm -NpmArguments @('run', 'db:generate')
    Invoke-Npm -NpmArguments @('run', 'db:migrate:deploy', '-w', 'server')

    # Preserve local data: seed only when the database contains no users.
    $userCountQuery = 'SELECT COUNT(*) FROM "User";'
    $userCount = $userCountQuery | & $dockerExecutable compose exec -T postgres sh -c 'psql -U $POSTGRES_USER -d $POSTGRES_DB -tA'
    if ($LASTEXITCODE -ne 0) { throw 'Could not check database contents.' }
    if (($userCount -join '').Trim() -eq '0') {
        Invoke-Npm -NpmArguments @('run', 'db:seed')
    }

    Write-Host 'Open http://localhost:5173/ . Press Ctrl+C to stop the app.'
    Invoke-Npm -NpmArguments @('run', 'dev')
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
