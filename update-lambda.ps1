# Alexa -> Todoist スキル用 Lambda の作成とデプロイ (PowerShell + AWS CLI)
#
# 事前準備:
#   - AWS CLI v2 と Node.js / npm は、なければこのスクリプトが winget でインストールします
#     (インストール後に `aws configure` だけはご自身で実行してください)
#   - パラメータは config.sample.json を config.json にコピーして編集してください
#     (config.json は .gitignore 済み。トークンを書いてもcommitされません)
#       Copy-Item config.sample.json config.json
#       .\update-lambda.ps1
#   - トークンは環境変数 TODOIST_API_TOKEN でも渡せます (このファイルには書かない)
#       $env:TODOIST_API_TOKEN = '<TodoistのAPIトークン>'
#
# 使い方:
#   .\update-lambda.ps1 -SkillId 'amzn1.ask.skill.xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx' -TodoistProjectId '<プロジェクトID>'
#
# 2回目以降は、同じコマンドでコードと設定の更新 (再デプロイ) になります。

param(
    # パラメータJSON (todoist_api_token と skill_param の配列)。-ConfigPath でファイルからも読める
    [string]$ConfigJson,
    [string]$ConfigPath,

    # スキルIDとプロジェクトIDは、同じ順番で複数指定できる (複数スキルで1つのLambdaを共有する場合)
    # 例: -SkillId 'id1','id2' -TodoistProjectId 'project1','project2'
    [string[]]$SkillId,               # Alexa開発者コンソールで確認できるスキルID
    [string[]]$TodoistProjectId,      # 追加先プロジェクトのID (URL末尾)

    [string]$FunctionName = 'alexa-todoist',
    [string]$Region       = 'us-west-2',   # 日本語スキル向けの推奨リージョン (米国西部/オレゴン)
    [string]$Runtime      = 'latest'   # latest = 利用可能な中で最も新しいNode.jsランタイムを自動選択
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

# --- パラメータJSONの読み込み (-ConfigJson / -ConfigPath があればそちらを優先) ---
$configToken = $null
if (-not $ConfigPath -and -not $ConfigJson -and -not $SkillId) {
    $defaultConfig = Join-Path $root 'config.json'
    if (Test-Path $defaultConfig) { $ConfigPath = $defaultConfig }
}
if ($ConfigPath) { $ConfigJson = Get-Content -Raw -Encoding UTF8 $ConfigPath }
if ($ConfigJson) {
    $config = $ConfigJson | ConvertFrom-Json
    if ($config.todoist_api_token) { $configToken = $config.todoist_api_token }
    if ($config.skill_param) {
        $SkillId = @($config.skill_param | ForEach-Object { $_.skill_id })
        $TodoistProjectId = @($config.skill_param | ForEach-Object { $_.project_id })
    }
}
if (-not $SkillId -or -not $TodoistProjectId) {
    throw 'スキルIDとプロジェクトIDが指定されていません。-ConfigJson / -ConfigPath か、-SkillId と -TodoistProjectId を指定してください。'
}

# aws CLI は外部コマンドなので、失敗しても PowerShell のエラーにはならない。
# 終了コードを見て失敗を検知し、そこで止めるための呼び出し口 (失敗時は例外を投げる)。
# エラーメッセージには引数 (環境変数に入れたトークンを含む) を載せないこと。
function Invoke-Aws {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )
    # Windows PowerShell 5.1 では、$ErrorActionPreference='Stop' のままだと
    # 外部コマンドの標準エラー出力だけで NativeCommandError になって止まってしまうため、
    # この関数の中だけ 'Continue' にして、終了コードで判定する
    $ErrorActionPreference = 'Continue'
    $output = & aws @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "$Label に失敗しました (終了コード $LASTEXITCODE)。`n$output"
    }
    return $output
}

# --- 0. 前提ツールの確認。なければ winget でインストールする ---
function Add-PathIfExists([string]$path) {
    if ((Test-Path $path) -and ($env:Path -notlike "*$path*")) { $env:Path += ";$path" }
}
function Install-WithWinget([string]$id, [string]$name) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "$name がなく、winget も見つかりません。先に Microsoft Store の「アプリインストーラー」を入れてから再実行してください。"
    }
    Write-Host "$name が見つからないため、winget でインストールします..."
    winget install --id $id -e --accept-source-agreements --accept-package-agreements
}

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    Install-WithWinget 'Amazon.AWSCLI' 'AWS CLI'
    Add-PathIfExists 'C:\Program Files\Amazon\AWSCLIV2'
    if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
        throw 'AWS CLI をインストールしましたが、このターミナルではまだ認識できません。PowerShellを開き直して再実行してください。'
    }
}
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
    Install-WithWinget 'OpenJS.NodeJS.LTS' 'Node.js'
    Add-PathIfExists 'C:\Program Files\nodejs'
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        throw 'Node.js をインストールしましたが、このターミナルではまだ認識できません。PowerShellを開き直して再実行してください。'
    }
}

# AWS CLI の認証情報が未設定なら、ここで止める (aws configure は対話操作のため自動化しない)
# ※ 失敗時の標準エラーで NativeCommandError にならないよう、一時的に 'Continue' にする
$prevEAP = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
aws sts get-caller-identity *> $null
$stsResult = $LASTEXITCODE
$ErrorActionPreference = $prevEAP
if ($stsResult -ne 0) {
    throw 'AWS CLI の認証情報が設定されていません。`aws configure` を実行してから、再実行してください。'
}

# --- 1. トークンを取得 (パラメータJSON > 環境変数 > 対話入力。ファイルには残さない) ---
$token = $configToken
if (-not $token) { $token = $env:TODOIST_API_TOKEN }
if (-not $token) {
    $secure = Read-Host 'Todoist API token' -AsSecureString
    $token = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
}

# --- 2. IAMロール (なければ作る) ---
$accountId = Invoke-Aws -Label 'アカウントIDの取得' -Arguments @(
    'sts', 'get-caller-identity', '--query', 'Account', '--output', 'text')
$roleName  = "$FunctionName-role"

# ロールが無いときの失敗は「作る合図」なので、ここは終了コードで存在判定だけする
# ※ そのままだと失敗時の標準エラーで NativeCommandError になり止まってしまうため、一時的に 'Continue' にする
$prevEAP = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$roleArn = aws iam get-role --role-name $roleName --query 'Role.Arn' --output text 2>$null
if ($LASTEXITCODE -ne 0) { $roleArn = $null }
$ErrorActionPreference = $prevEAP
if (-not $roleArn) {
    $trust = @{
        Version   = '2012-10-17'
        Statement = @(@{
            Effect    = 'Allow'
            Principal = @{ Service = 'lambda.amazonaws.com' }
            Action    = 'sts:AssumeRole'
        })
    } | ConvertTo-Json -Depth 5
    $trustFile = Join-Path $env:TEMP 'alexa-todoist-trust.json'
    # BOM付きUTF-8だと AWS CLI の JSON 読み込みが失敗することがあるため、BOMなしで書く
    [System.IO.File]::WriteAllText($trustFile, $trust, (New-Object System.Text.UTF8Encoding($false)))

    $roleArn = Invoke-Aws -Label 'IAMロールの作成' -Arguments @(
        'iam', 'create-role', '--role-name', $roleName,
        '--assume-role-policy-document', "file://$trustFile",
        '--query', 'Role.Arn', '--output', 'text')
    Invoke-Aws -Label 'IAMロールへのポリシー付与' -Arguments @(
        'iam', 'attach-role-policy', '--role-name', $roleName,
        '--policy-arn', 'arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole') | Out-Null
    Write-Host 'IAMロールを作成しました。反映まで少し待ちます...'
    Start-Sleep -Seconds 10   # IAMの反映待ち (作りたてはLambda作成が失敗することがある)
}
Write-Host "Role: $roleArn"

# --- 3. デプロイパッケージ (ZIP) を作る ---
$build = Join-Path $root 'build'
if (Test-Path $build) { Remove-Item $build -Recurse -Force }
New-Item -ItemType Directory $build | Out-Null
Copy-Item (Join-Path $root 'lambda\*') $build -Recurse

Push-Location $build
try {
    # npm / tar も外部コマンドで、警告が標準エラーに出るだけで止まらないよう 'Continue' にし、終了コードで判定する
    $ErrorActionPreference = 'Continue'
    npm install --omit=dev | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw '依存関係のインストール (npm install) に失敗しました。'
    }
    $zip = Join-Path $root 'function.zip'
    if (Test-Path $zip) { Remove-Item $zip -Force }
    if (Get-Command tar -ErrorAction SilentlyContinue) {
        # Windows標準の tar はZIP内のパス区切りが '/' になり、Lambda (Linux) で正しく読める
        tar -a -c -f $zip *
        if ($LASTEXITCODE -ne 0) {
            throw 'デプロイパッケージ (ZIP) の作成に失敗しました。'
        }
    } else {
        $ErrorActionPreference = 'Stop'
        Compress-Archive -Path "$build\*" -DestinationPath $zip
    }
    $ErrorActionPreference = 'Stop'
} finally {
    $ErrorActionPreference = 'Stop'
    Pop-Location
}
Write-Host "Package: $zip"

# --- 4. Lambda関数 (なければ作成、あれば更新) ---
if ($SkillId.Count -ne $TodoistProjectId.Count) {
    throw 'SkillId と TodoistProjectId は同じ個数で、同じ順番に指定してください'
}
$projectMap = @{}
for ($i = 0; $i -lt $SkillId.Count; $i++) { $projectMap[$SkillId[$i]] = $TodoistProjectId[$i] }
$envJson = @{
    Variables = @{
        TODOIST_API_TOKEN   = $token
        TODOIST_PROJECT_ID  = $TodoistProjectId[0]
        TODOIST_PROJECT_MAP = ($projectMap | ConvertTo-Json -Compress)
    }
} | ConvertTo-Json -Compress
$envFile = Join-Path $root 'build\env.json'
New-Item -ItemType Directory -Force -Path (Split-Path $envFile) | Out-Null
[System.IO.File]::WriteAllText($envFile, $envJson, (New-Object System.Text.UTF8Encoding $false))
$envVars = "file://$envFile"

# 関数が無いときの失敗は「作る合図」なので、ここは終了コードで存在判定だけする (上記と同じ理由で一時的に 'Continue')
$prevEAP = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$exists = aws lambda get-function --function-name $FunctionName --region $Region 2>$null
if ($LASTEXITCODE -ne 0) { $exists = $null }
$ErrorActionPreference = $prevEAP
# ランタイム: latest の場合は新しい順に試し、利用可能な最初のものを使う。
# 将来のバージョンも候補に入れておくことで、対応が始まった時点で自動的にそちらへ移る。
$runtimeCandidates = if ($Runtime -eq 'latest') {
    @('nodejs30.x', 'nodejs28.x', 'nodejs26.x', 'nodejs24.x', 'nodejs22.x')
} else { @($Runtime) }
$deployed = $false
foreach ($candidate in $runtimeCandidates) {
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    if ($exists) {
        aws lambda update-function-configuration --function-name $FunctionName `
            --region $Region --runtime $candidate --handler 'index.handler' `
            --timeout 10 --memory-size 256 --environment $envVars *> $null
    } else {
        aws lambda create-function --function-name $FunctionName `
            --region $Region --runtime $candidate --role $roleArn `
            --handler 'index.handler' --zip-file "fileb://$zip" `
            --timeout 10 --memory-size 256 --environment $envVars *> $null
    }
    $deployResult = $LASTEXITCODE
    $ErrorActionPreference = $prevEAP
    if ($deployResult -eq 0) {
        Write-Host "ランタイム: $candidate"
        $deployed = $true
        break
    }
    Write-Host "$candidate は利用できないため、次の候補を試します"
}
if (-not $deployed) { throw 'Lambda関数の作成/設定更新に失敗しました。ランタイム以外の原因も考えられるため、AWSコンソールや認証情報を確認してください。' }
if ($exists) {
    Invoke-Aws -Label 'Lambda関数の設定反映待ち' -Arguments @(
        'lambda', 'wait', 'function-updated', '--function-name', $FunctionName,
        '--region', $Region) | Out-Null
    Invoke-Aws -Label 'Lambda関数のコード更新' -Arguments @(
        'lambda', 'update-function-code', '--function-name', $FunctionName,
        '--region', $Region, '--zip-file', "fileb://$zip") | Out-Null
    Write-Host 'Lambda関数を更新しました'
} else {
    Write-Host 'Lambda関数を作成しました'
}
Invoke-Aws -Label 'Lambda関数の有効化待ち' -Arguments @(
    'lambda', 'wait', 'function-active-v2', '--function-name', $FunctionName,
    '--region', $Region) | Out-Null

# --- 5. Alexaからの呼び出しを許可する (Alexa Skills Kitトリガー相当) ---
# スキルごとに許可が要る。既に同じ設定があると add-permission は失敗するので、
# その場合は削除して入れ直す (try/catch では拾えないため終了コードで見る)。
for ($i = 0; $i -lt $SkillId.Count; $i++) {
    $statementId = if ($i -eq 0) { 'AlexaSkillsKit' } else { "AlexaSkillsKit$($i + 1)" }
    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    aws lambda add-permission --function-name $FunctionName --region $Region `
        --statement-id $statementId --action 'lambda:InvokeFunction' `
        --principal 'alexa-appkit.amazon.com' --event-source-token $SkillId[$i] 2>$null
    $addPermissionResult = $LASTEXITCODE
    $ErrorActionPreference = $prevEAP
    if ($addPermissionResult -ne 0) {
        Invoke-Aws -Label 'Alexaからの呼び出し許可の入れ直し (古い許可の削除)' -Arguments @(
            'lambda', 'remove-permission', '--function-name', $FunctionName,
            '--region', $Region, '--statement-id', $statementId) | Out-Null
        Invoke-Aws -Label 'Alexaからの呼び出し許可' -Arguments @(
            'lambda', 'add-permission', '--function-name', $FunctionName,
            '--region', $Region, '--statement-id', $statementId,
            '--action', 'lambda:InvokeFunction', '--principal', 'alexa-appkit.amazon.com',
            '--event-source-token', $SkillId[$i]) | Out-Null
    }
}

$functionArn = Invoke-Aws -Label 'Lambda関数のARN取得' -Arguments @(
    'lambda', 'get-function', '--function-name', $FunctionName, '--region', $Region,
    '--query', 'Configuration.FunctionArn', '--output', 'text')

Write-Host ''
Write-Host 'デプロイ完了。次のARNを、Alexa開発者コンソールの'
Write-Host '「ビルド > エンドポイント」のデフォルトエンドポイントに貼ってください:'
Write-Host $functionArn

# トークンを含む一時ファイルを残さない
Remove-Item $envFile -ErrorAction SilentlyContinue
