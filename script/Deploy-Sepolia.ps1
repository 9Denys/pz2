param(
    [ValidateSet('Prepare', 'Simulate', 'Broadcast')]
    [string]$Mode = 'Simulate',
    [string]$Deployer
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$forge = Join-Path $project '.tools/foundry/forge.exe'
$cast = Join-Path $project '.tools/foundry/cast.exe'
$marker = Join-Path $project 'broadcast/sepolia.lock'
$rpc = $env:SEPOLIA_RPC_URL
$account = 'pz2-sepolia-a'

function Read-CastResult([string[]]$Parameters) {
    $value = & $cast @Parameters
    if ($LASTEXITCODE -ne 0 -or -not $value) { throw 'Cast failed. Stop and inspect the RPC or wallet.' }
    ($value -join '').Trim()
}

function Assert-Sepolia {
    if ((Read-CastResult @('chain-id','--rpc-url',$rpc)) -ne '11155111') { throw 'Expected Sepolia.' }
    $genesis = Read-CastResult @('block','0','--field','hash','--rpc-url',$rpc)
    if ($genesis -ne '0x25a5cc106eea7138acab33231d7160d69cb777ee0c2c553fcddf5138993e6dd9') {
        throw 'Unexpected genesis hash.'
    }
    $latest = Read-CastResult @('nonce',$Deployer,'--block','latest','--rpc-url',$rpc)
    $pending = Read-CastResult @('nonce',$Deployer,'--block','pending','--rpc-url',$rpc)
    if ($latest -ne $pending) { throw 'Resolve pending transactions before simulating.' }
    $latest
}

if ((Test-Path -LiteralPath $marker) -or (Test-Path -LiteralPath (Join-Path $project 'deployments/11155111.json'))) {
    throw 'Sepolia deployment already recorded or started. Inspect receipts before recovery.'
}
if ($Mode -ne 'Prepare') {
    if ($rpc -notin @('https://rpc.sepolia.ethpandaops.io','https://ethereum-sepolia-rpc.publicnode.com')) {
        throw 'Set SEPOLIA_RPC_URL to a documented keyless HTTPS endpoint.'
    }
    if ($Deployer -notmatch '^0x[0-9a-f]{40}$' -or $Deployer -match '^0x0{40}$') { throw 'Expected public address A.' }
    # Public addresses of the ten default Anvil accounts.
    if ($Deployer -in @(
        '0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266','0x70997970c51812dc3a010c7d01b50e0d17dc79c8',
        '0x3c44cdddb6a900fa2b585dd299e03d12fa4293bc','0x90f79bf6eb2c4f870365e785982e1f101e93b906',
        '0x15d34aaf54267db7d7c367839aaf71a00a2c6a65','0x9965507d1a55bcc2695c58ba16fb37d819b0a4dc',
        '0x976ea74026e726554db657fa54763abd0c3a0aa9','0x14dc79964da2c08b23698b3d3cc7ca32193d9955',
        '0x23618e81e3f5cdf7f54c3d65f7fbc0abf5b21e8f','0xa0ee7a142d267c1f36714e4a8f75612f20a79720'
    )) { throw 'Default Anvil account rejected.' }
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('pz2-sepolia-' + [Guid]::NewGuid().ToString('N'))
if ($work -match '[^\x00-\x7F]') { throw 'An ASCII TEMP directory is required.' }
New-Item -ItemType Directory -Path $work | Out-Null
Write-Host "ASCII workspace: $work"
$files = Get-Item -LiteralPath (Join-Path $project 'foundry.toml'), (Join-Path $project 'script/Deploy.s.sol')
foreach ($dir in @('src','lib/forge-std/src','lib/openzeppelin-contracts/contracts')) {
    $files += Get-ChildItem -LiteralPath (Join-Path $project $dir) -Recurse -File -Filter '*.sol'
}
foreach ($file in $files) {
    $dest = Join-Path $work $file.FullName.Substring($project.Length + 1)
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
    Copy-Item -LiteralPath $file.FullName -Destination $dest
    if ((Get-FileHash -LiteralPath $dest).Hash -ne (Get-FileHash -LiteralPath $file.FullName).Hash) {
        throw 'Source copy mismatch.'
    }
}

$previousSolc = $env:FOUNDRY_SOLC
Push-Location -LiteralPath $work
try {
    $env:FOUNDRY_SOLC = (Resolve-Path -LiteralPath (Join-Path $project '.tools/solc/solc.exe')).Path
    & $forge build --offline
    if ($LASTEXITCODE) { throw 'Build failed.' }
    if ($Mode -eq 'Prepare') { return }

    $nonce = Assert-Sepolia
    Write-Host "A = $Deployer, nonce = $nonce"
    $plan = @('script','script/Deploy.s.sol:Deploy','--sig','run(address,address,uint256)',
        $Deployer,$Deployer,'11155111','--sender',$Deployer,'--rpc-url',$rpc,'--hardfork','amsterdam','--slow')
    & $forge @plan
    if ($LASTEXITCODE) { throw 'Simulation failed.' }
    if ($Mode -ne 'Broadcast') { return }

    if ((Read-CastResult @('wallet','address','--account',$account)) -ne $Deployer) { throw 'Signer mismatch.' }
    if ((Read-Host "Check gas, funding and history. Type DEPLOY 11155111 $nonce to proceed") -cne "DEPLOY 11155111 $nonce") {
        throw 'Cancelled.'
    }
    if ((Assert-Sepolia) -ne $nonce) { throw 'Sender nonce changed.' }
    if (Test-Path -LiteralPath (Join-Path $project 'deployments/11155111.json')) { throw 'Deployment exists.' }
    # Atomic reservation survives partial submissions. Keep this workspace for recovery.
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($marker)) | Out-Null
    $stream = [IO.File]::Open($marker, 'CreateNew', 'Write', 'None')
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes("$work`n$Deployer`n$nonce`n")
        $stream.Write($bytes, 0, $bytes.Length)
    } finally { $stream.Dispose() }
    & $forge @plan --account $account --broadcast
    if ($LASTEXITCODE) { throw 'Keep the lock and workspace. Inspect pending transactions and receipts.' }
} finally {
    Pop-Location
    $env:FOUNDRY_SOLC = $previousSolc
}
