param(
    [string]$RpcUrl = 'http://127.0.0.1:8545',
    [string]$Deployer,
    [string]$InitialAdmin
)

$ErrorActionPreference = 'Stop'
if ($RpcUrl -notmatch '^http://127\.0\.0\.1:[0-9]{1,5}/?$') {
    throw 'Потрібна адреса локального RPC http://127.0.0.1:<порт>.'
}
$project = (Get-Location).Path
$forge = Join-Path $project '.tools/foundry/forge.exe'
$cast = Join-Path $project '.tools/foundry/cast.exe'
$solc = (Resolve-Path -LiteralPath '.tools/solc/solc.exe').Path

function Invoke-Native {
    param([string]$Executable, [string[]]$Arguments)
    $output = & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$([IO.Path]::GetFileName($Executable)) завершився з кодом $LASTEXITCODE." }
    $output
}

function Get-ChainId {
    (Invoke-Native $cast @('chain-id', '--rpc-url', $RpcUrl)).Trim()
}

if ((Get-ChainId) -ne '31337') { throw 'Для локального розгортання потрібен Chain ID 31337.' }
$clientVersion = Invoke-Native $cast @('rpc', 'web3_clientVersion', '--rpc-url', $RpcUrl)
if ($clientVersion -notmatch '(?i)anvil') { throw 'Потрібний локальний вузол Anvil.' }
$accounts = (Invoke-Native $cast @('rpc', 'eth_accounts', '--rpc-url', $RpcUrl)) -join '' | ConvertFrom-Json
if (-not $Deployer) { $Deployer = $accounts[0] }
if (-not $InitialAdmin) { $InitialAdmin = $Deployer }
foreach ($account in @($Deployer, $InitialAdmin)) {
    if ($account -notmatch '^0x[0-9a-fA-F]{40}$' -or $account -match '^0x0{40}$') {
        throw 'Потрібна ненульова адреса EVM.'
    }
}
if ($Deployer -notin $accounts) { throw 'Підписант має бути розблокованим акаунтом локального Anvil.' }

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$copy = Join-Path $tempRoot ('pz2-deploy-' + [Guid]::NewGuid().ToString('N'))
if ($copy -match '[^\x00-\x7F]') { throw 'Foundry на Windows потребує тимчасового ASCII-шляху.' }
$priorSolc = $env:FOUNDRY_SOLC
$priorOffline = $env:FOUNDRY_OFFLINE
New-Item -ItemType Directory -Path $copy | Out-Null
try {
    foreach ($name in @('src', 'lib', 'foundry.toml')) {
        Copy-Item -LiteralPath (Join-Path $project $name) -Destination $copy -Recurse
    }
    New-Item -ItemType Directory -Path (Join-Path $copy 'script') | Out-Null
    Copy-Item -LiteralPath (Join-Path $project 'script/Deploy.s.sol') -Destination (Join-Path $copy 'script')
    foreach ($source in (Get-ChildItem -LiteralPath $copy -Recurse -File)) {
        $relative = $source.FullName.Substring($copy.Length + 1)
        if ((Get-FileHash -LiteralPath $source.FullName).Hash -ne (Get-FileHash -LiteralPath (Join-Path $project $relative)).Hash) {
            throw "SHA-256 відрізняється для $relative."
        }
    }
    $env:FOUNDRY_SOLC = $solc
    $env:FOUNDRY_OFFLINE = 'true'
    Push-Location -LiteralPath $copy
    try {
        $null = Invoke-Native $forge @('script', 'script/Deploy.s.sol:Deploy', '--sig', 'run(address,address,uint256)',
            $Deployer, $InitialAdmin, '31337', '--rpc-url', $RpcUrl, '--sender', $Deployer, '--unlocked', '--broadcast', '--slow')
        $result = Get-Content -Raw -LiteralPath 'broadcast/Deploy.s.sol/31337/run-latest.json' | ConvertFrom-Json
        if ($result.transactions.Count -ne 4 -or $result.receipts.Count -ne 4) { throw 'Очікувалися чотири квитанції.' }
        $deployment = [ordered]@{ chainId = 31337; contracts = [ordered]@{}; deploymentBlock = 0 }
        foreach ($tx in $result.transactions) {
            $receipt = Invoke-Native $cast @('receipt', $tx.hash, '--json', '--rpc-url', $RpcUrl) | ConvertFrom-Json
            if ($receipt.status -ne '0x1') { throw "Транзакція $($tx.hash) не пройшла." }
            if ($tx.transactionType -eq 'CREATE') {
                $address = $receipt.contractAddress
                if ($tx.contractName -notin @('CreatorRegistry', 'RewardToken', 'CampaignManager') -or
                    $address -in $deployment.contracts.Values -or $address -notmatch '^0x[0-9a-fA-F]{40}$') {
                    throw 'Несподіваний контракт у квитанції.'
                }
                if ((Invoke-Native $cast @('code', $address, '--rpc-url', $RpcUrl)) -eq '0x') { throw 'Немає байткоду.' }
                $deployment.contracts.Add($tx.contractName, $address)
                $deployment.deploymentBlock = [Math]::Max($deployment.deploymentBlock, [Convert]::ToInt64($receipt.blockNumber.Substring(2), 16))
            }
        }
        if ($deployment.contracts.Count -ne 3 -or (Get-ChainId) -ne '31337') { throw 'Конфігурація мережі змінилася.' }
        $owner = Invoke-Native $cast @('call', $deployment.contracts.RewardToken, 'owner()(address)', '--rpc-url', $RpcUrl)
        if ($owner -ne $deployment.contracts.CampaignManager) { throw 'Власником CFR має бути менеджер.' }
        $token = $deployment.contracts.RewardToken
        $manager = $deployment.contracts.CampaignManager
        $registry = $deployment.contracts.CreatorRegistry
        $role = Invoke-Native $cast @('call', $registry, 'DEFAULT_ADMIN_ROLE()(bytes32)', '--rpc-url', $RpcUrl)
        $isAdmin = Invoke-Native $cast @('call', $registry, 'hasRole(bytes32,address)(bool)', $role, $InitialAdmin, '--rpc-url', $RpcUrl)
        $supply = Invoke-Native $cast @('call', $token, 'totalSupply()(uint256)', '--rpc-url', $RpcUrl)
        $paused = Invoke-Native $cast @('call', $manager, 'paused()(bool)', '--rpc-url', $RpcUrl)
        $page = (Invoke-Native $cast @('call', $manager, 'getCampaigns(uint256,uint256)((address,string,string,uint256,uint64,uint256,uint8)[],uint256)', '1', '1', '--rpc-url', $RpcUrl)) -join ' '
        $balance = Invoke-Native $cast @('balance', $manager, '--rpc-url', $RpcUrl)
        if ($isAdmin -ne 'true' -or $supply -ne '0' -or $paused -ne 'false' -or $page -ne '[] 0' -or $balance -ne '0') {
            throw 'Неправильний початковий стан контрактів.'
        }
        $folder = Join-Path $project 'deployments'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $json = $deployment | ConvertTo-Json -Depth 3
        [IO.File]::WriteAllText((Join-Path $folder '31337.json'), $json + [Environment]::NewLine)
        $json
    } finally {
        Pop-Location
    }
} finally {
    $env:FOUNDRY_SOLC = $priorSolc
    $env:FOUNDRY_OFFLINE = $priorOffline
    $resolved = (Resolve-Path -LiteralPath $copy).Path
    if ($resolved -eq $copy -and [IO.Path]::GetDirectoryName($resolved) -eq $tempRoot) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
