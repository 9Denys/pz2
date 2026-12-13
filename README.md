# Crowdfunding — практичне заняття №2

Варіант A — краудфандинг із поверненням коштів. Три смарт-контракти Ethereum та вебзастосунок на JavaScript із Vite, ethers.js і MetaMask.

[Відкрити застосунок на GitHub Pages](https://9denys.github.io/pz2/)

## Що робить система

Автор створює кампанію, вказує ціль у ETH та дедлайн. Вкладники можуть робити кілька внесків. Збір триває до дедлайну, навіть якщо цілі досягнуто раніше. Після дедлайну будь-хто може зафіксувати результат.

- Якщо зібрано щонайменше цільову суму, автор забирає весь збір. Кожен вкладник окремо отримує винагороду за курсом **1 ETH = 1 CFR** до або після виплати автору.
- Якщо цілі не досягнуто, кожен вкладник повертає свій внесок. CFR за таку кампанію не нараховуються. Комісії за транзакції не повертаються.

CFR — навчальний токен без гарантованої грошової вартості.

## Ролі

| Роль | Можливості |
|---|---|
| Адміністратор | Надає та відкликає ролі, вмикає й вимикає аварійну паузу |
| Автор | Створює кампанії та отримує ETH із власних успішних зборів |
| Вкладник | Самостійно реєструється, вносить ETH, отримує CFR або повертає внески |

Відкликання ролі забороняє нові дії за цією роллю. Права на вже зароблені виплати, повернення та винагороди зберігаються.

Під час паузи недоступні створення кампаній, внески, виплати, повернення та отримання CFR. Перегляд і фіналізація залишаються доступними. Дедлайни не переносяться.

## Технології

| Компонент | Стек і перевірені версії |
|---|---|
| Контракти | Solidity 0.8.35, EVM Cancun, OpenZeppelin Contracts 5.7.0 |
| Розробка й тести | Foundry 1.10.1 (Forge, Anvil, Cast), forge-std 1.17.0 |
| Статичний аналіз | Python 3.14.6, Slither 0.11.6 |
| Вебзастосунок | JavaScript, HTML, CSS, Vite 8.4.2, ethers.js 6.17.0, MetaMask |
| Збірка вебзастосунку | Node.js 24.18.0, npm 11.16.0 |

## Структура

| Шлях | Призначення |
|---|---|
| [src/CreatorRegistry.sol](src/CreatorRegistry.sol) | Керування ролями через OpenZeppelin AccessControl |
| [src/CampaignManager.sol](src/CampaignManager.sol) | Кампанії, облік ETH, фіналізація, виплати, повернення та пауза |
| [src/RewardToken.sol](src/RewardToken.sol) | Токен винагород CFR стандарту ERC-20 |
| [src/interfaces/](src/interfaces/) | Інтерфейси реєстру та токена |
| [frontend/](frontend/) | Вебінтерфейс, ABI, підключення MetaMask і тести JavaScript |
| [script/](script/) | Скрипти розгортання в Anvil і Sepolia |
| [deployments/](deployments/) | Адреси контрактів для кожної мережі |
| [test/](test/) | Тести Foundry, фазинг, інваріанти та локальна демонстрація повторного входу |
| [ci/](ci/) | Перевірки покриття, Slither і збірки вебзастосунку |

`CampaignManager` зберігає ETH, перевіряє ролі через `ICreatorRegistry` і випускає CFR через `IRewardToken`. Право емісії належить лише менеджеру. Вебзастосунок читає дані з блокчейну через ethers.js, а користувач підписує транзакції в MetaMask.

## Встановлення та запуск

У Windows виконуй команди PowerShell із кореня проєкту. Для роботи з наявними контрактами Sepolia достатньо Node.js із npm та розширення MetaMask у браузері.

```powershell
npm.cmd --prefix frontend ci
npm.cmd --prefix frontend run dev -- --host 127.0.0.1 --port 5173 --strictPort
```

Відкрий [http://127.0.0.1:5173](http://127.0.0.1:5173) і натисни **Connect Wallet**.

[.env.example](.env.example) містить приклади для розгортання й верифікації. `SEPOLIA_RPC_URL` читає `Deploy-Sepolia.ps1` із середовища, а `ETHERSCAN_API_KEY` використовує Forge для верифікації. `ANVIL_RPC_URL` у зразку лише показує локальну адресу. Для її зміни передай `-RpcUrl` скрипту `Deploy-Local.ps1` і задай `VITE_ANVIL_RPC_URL` перед запуском Vite.

### Sepolia

У MetaMask вибери **Sepolia** з Chain ID `11155111`. Застосунок використовує адреси з [deployments/11155111.json](deployments/11155111.json). Файл `.env` і повторне розгортання не потрібні.

| Контракт | Верифікований код на Etherscan |
|---|---|
| CreatorRegistry | [0x7254c99D4b048c7cEEc665DE15Ad2969eEd35e37](https://sepolia.etherscan.io/address/0x7254c99D4b048c7cEEc665DE15Ad2969eEd35e37#code) |
| RewardToken | [0x5D6F7065CB21587D3e7aC768bd4605BA47fB4436](https://sepolia.etherscan.io/address/0x5D6F7065CB21587D3e7aC768bd4605BA47fB4436#code) |
| CampaignManager | [0xcafb42a288F921af975F1fd57692EA3A4CE28420](https://sepolia.etherscan.io/address/0xcafb42a288F921af975F1fd57692EA3A4CE28420#code) |

У Sepolia через MetaMask перевірено дві кампанії з ціллю 0,001 ETH кожна.

| Кампанія | Зібрано | Результат |
|---|---:|---|
| Sepolia Education | 0,0015 ETH (150%) | `Paid` — автор отримав 0,0015 ETH, вкладник отримав 0,0015 CFR |
| Sepolia Community | 0,0004 ETH (40%) | `Failed` — вкладник повернув 0,0004 ETH |

### Локальна мережа Anvil

У Windows x64 використовуй для проєкту й `TEMP` шляхи з символами ASCII. У чистій копії один раз виконай цей блок із `curl.exe` і `tar.exe`. Він перевіряє SHA-256, встановлює Foundry та solc у `.tools/`, а бібліотеки — у `lib/` згідно з [foundry.toml](foundry.toml). Для звірки результатів Slither файли бібліотек отримують закінчення рядків CRLF, як у [ci/install.sh](ci/install.sh).

```powershell
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path .tools/foundry,.tools/solc,lib/forge-std,lib/openzeppelin-contracts | Out-Null
function Get-ProjectFile($url, $file, $sha256) {
    curl.exe -fsSL --retry 3 $url -o $file
    if ($LASTEXITCODE -ne 0 -or (Get-FileHash $file -Algorithm SHA256).Hash -ne $sha256) { throw $file }
}
Get-ProjectFile 'https://github.com/foundry-rs/foundry/releases/download/v1.10.1/foundry_v1.10.1_win32_amd64.zip' .tools/foundry.zip '997c006ff3ba51f685886c1cb4d4a81eae3643b531ede0a1b84b312507f46d8e'
Get-ProjectFile 'https://binaries.soliditylang.org/windows-amd64/solc-windows-amd64-v0.8.35+commit.47b9dedd.exe' .tools/solc/solc.exe '80e7c896cf5de05ecf0e009a624a2d7c0e05fb8daa9da10a4c447f5bc40c6eb7'
Get-ProjectFile 'https://codeload.github.com/foundry-rs/forge-std/tar.gz/f3dae6e6ee381f25eb6a246f7da9b85c91a68219' .tools/std.tgz 'e1eab5f0891018e368a0417bfe266d93f8b9af9484e5a15b15f87f1f4b7c50aa'
Get-ProjectFile 'https://codeload.github.com/OpenZeppelin/openzeppelin-contracts/tar.gz/cab19933c33c2ad1d4c7a84864a3601dddfd16f3' .tools/oz.tgz '55d04b52de7ee78e036ec8fcf23f82fd65b05fc18c9f4a2bec825c224a85a178'
tar.exe -xf .tools/foundry.zip -C .tools/foundry
tar.exe -xf .tools/std.tgz -C lib/forge-std --strip-components=1
tar.exe -xf .tools/oz.tgz -C lib/openzeppelin-contracts --strip-components=1
$utf8 = [Text.UTF8Encoding]::new($false)
Get-ChildItem lib/forge-std/src,lib/openzeppelin-contracts/contracts -Recurse -Filter *.sol | ForEach-Object {
    $text = [IO.File]::ReadAllText($_.FullName) -replace '\r?\n', "`r`n"
    [IO.File]::WriteAllText($_.FullName, $text, $utf8)
}
```

Запусти Anvil у першому терміналі. Для першого імпорту акаунтів пропусти `--silent` і вимкни запис та демонстрацію екрана.

```powershell
.\.tools\foundry\anvil.exe --host 127.0.0.1 --port 8545 --chain-id 31337 --hardfork cancun --silent
```

В [Anvil](https://www.getfoundry.sh/reference/anvil/anvil) 1.10.1 `--silent` приховує список ключів. Імпортуй акаунти №0 і №1 за їхніми приватними ключами з термінала в окремий тестовий профіль MetaMask. Стандартні ключі Anvil загальновідомі. Використовуй їх лише локально.

У другому терміналі розгорни контракти.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\script\Deploy-Local.ps1
```

Скрипт призначає перший акаунт Anvil адміністратором, передає менеджеру право емісії CFR і оновлює [deployments/31337.json](deployments/31337.json). Після цього запусти або перезапусти Vite.

У MetaMask додай локальну мережу й підключи обидва тестові акаунти.

| Поле | Значення |
|---|---|
| Назва | Anvil |
| RPC URL | `http://127.0.0.1:8545` |
| Chain ID | `31337` |
| Валюта | ETH |

## Перевірка у браузері

Сценарій розрахований на нове розгортання в Anvil. Для повторення в Sepolia потрібні окремі акаунти з відповідними ролями й тестовим ETH для внесків і комісій.

1. Підключи перший акаунт. У **Admin** введи власну адресу, натисни **Grant creator** і підтвердь транзакцію в MetaMask.
2. У **Create** створи дві кампанії з різними назвами, описами, ціллю `0.001` ETH і дедлайнами через кілька хвилин.
3. Перемкнися на другий акаунт. У **My Activity** натисни **Register as contributor**.
4. У **Campaigns** відкрий першу кампанію та внеси `0.0015` ETH через **Contribute**. У другу внеси `0.0004` ETH. Дочекайся статусу **Confirmed** для кожної транзакції.
5. Після настання кожного дедлайну відкрий відповідну кампанію й натисни **Finalize campaign**.
6. З акаунта вкладника натисни **Claim reward** у першій кампанії та **Claim refund** у другій. Перевір баланси ETH і CFR у **My Activity**.
7. Перемкнися на автора й натисни **Withdraw funds** у першій кампанії. Її стан зміниться на `Paid`.
8. У **Admin** натисни **Pause operations**. Перевір, що кампанії можна переглядати, а створення нової недоступне. Віднови роботу через **Resume operations**.

## Перевірки

Тести JavaScript і збірка вебзастосунку у PowerShell.

```powershell
npm.cmd --prefix frontend test
npm.cmd --prefix frontend run build
```

Для запуску Forge у Windows після встановлення інструментів налаштуй поточний сеанс PowerShell.

```powershell
$env:Path = "$PWD\.tools\foundry;$env:Path"
$env:FOUNDRY_SOLC = (Resolve-Path .\.tools\solc\solc.exe).Path
forge build --offline
```

У [ReentrancyDemo.t.sol](test/ReentrancyDemo.t.sol) два вкладники вносять по 1 wei. Навчальна модель двічі виплачує кошти першому вкладнику, залишаючи другого без повернення. `CampaignManager` відхиляє вкладений виклик із помилкою `ReentrancyGuardReentrantCall`, і кожен отримує свій 1 wei. Обидва тести можна запустити окремо в локальній EVM.

```powershell
forge test --offline --match-path test/ReentrancyDemo.t.sol -vvvv
```

Для перевірки контрактів у чистій копії на Linux x86-64 з Python 3.14.6 виконай у Bash команди нижче. Після `ci/install.sh` виконай надруковану команду `export` у тому самому терміналі.

```bash
python3 -m venv .venv
source .venv/bin/activate
bash ci/install.sh
```

```bash
mkdir reports
export FOUNDRY_INVARIANT_WORKERS=1
forge fmt --check
forge build --offline
forge test --offline --fuzz-seed 0x7001 -vv
forge coverage --offline --report summary --report lcov --report-file reports/lcov.info
python ci/coverage_gate.py reports/lcov.info
forge test --offline --gas-report
python ci/slither_gate.py
```

| Перевірка | Результат |
|---|---|
| Solidity | 69/69 тестів, зокрема два тести повторного входу |
| JavaScript | 8/8 тестів |
| Покриття трьох робочих контрактів | 100% рядків (101/101) і 100% гілок (30/30) |
| Фазинг | 7 тестів по 256 прогонів |
| Інваріант фінансового обліку | 8 192 виклики без відкатів |
| Slither | 24 зауваження — 1 High, 3 Low, 20 Informational |

Під час вимірювання Forge вимикає оптимізатор і попереджає, що не всі ділянки коду вдалося зіставити з інструкціями EVM. Відсотки охоплюють лише рядки й гілки трьох контрактів, які Forge врахував у LCOV.

Після оптимізації окремий виклик `createCampaign` витрачає на 5 154 одиниці газу менше, а `contribute` — на 1 991 менше.

Зауваження Slither рівня High стосується переказу ETH у `_payCaller`. Менеджер перевіряє право на виплату, визначає суму за записами кампанії та оновлює стан до переказу. Фінансові операції захищено `nonReentrant`.

## GitHub Actions

[Workflow](.github/workflows/crowdfunding.yml) для push і pull request перевіряє форматування, збірку, тести, покриття та відповідність результатів Slither [переліку розглянутих зауважень](ci/slither-baseline.json). [Успішний запуск для коміту `932ac8c`](https://github.com/9Denys/pz2/actions/runs/49114938553) опублікував вебзастосунок із гілки `main`. На GitHub Pages перевірено перегляд кампаній Sepolia в режимі читання. Фінансові операції в Sepolia виконано через локально запущений вебзастосунок із MetaMask.
