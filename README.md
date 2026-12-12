# alexa-todoist

Alexaに声をかけると、Todoistの決まったプロジェクトにタスクを追加する、個人用のAlexaカスタムスキルです。

「アレクサ、田中で醤油を追加して」のように使います。

## 前提

- **個人用スキルです。一般公開（審査に出して配信）はしないでください。** 自分のTodoistのアクセストークンを使うため、公開すると利用者全員のタスクが自分のTodoistに入ってしまいます。
- Alexa-hostedスキルは2026年12月8日以降、新規作成できません。本リポジトリは、自分のAWSアカウントのLambdaで動かす自己ホスティング前提です。
- AWSアカウントが必要です。Lambdaは毎月100万リクエスト＋400,000GB秒までの無料枠（継続する常時無料枠）があり、この用途では実質0円です。

## 全体像

```mermaid
flowchart LR
    U["利用者<br/>「田中で<br/>醤油を追加して」"] --> E["Echo"]
    E --> A["Alexaサービス<br/>スキル「田中」<br/>TodoistIntent<br/>AMAZON.Food"]
    A -->|"タスク名"| L["AWS Lambda<br/>us-west-2<br/>index.js<br/>環境変数:<br/>トークン等"]
    L -->|"POST<br/>/api/v1/tasks"| T["Todoist<br/>指定<br/>プロジェクト"]
    L -.->|"「追加しました」"| E

    PC["PC<br/>(PowerShell)<br/>update-lambda.ps1"] -->|"IAMロール /<br/>Lambdaの<br/>作成・更新"| L
    PC -->|"ARNを表示"| DC["Alexa開発者<br/>コンソール<br/>エンドポイント<br/>にARNを設定"]
    DC -.->|"スキルと<br/>Lambdaを<br/>ひも付け"| A
```

## 構成

```
alexa-todoist/
├─ update-lambda.ps1              # AWSリソースの作成とデプロイ (PowerShell + AWS CLI)
├─ config.sample.json              # パラメータファイルのテンプレート (コピーして config.json を作る)
├─ interaction-model.json  # Alexa開発者コンソールのJSONエディタに貼る対話モデル
└─ lambda/
   ├─ index.js             # スキルのコード
   └─ package.json         # ask-sdk-core の依存定義
```

`build/` と `function.zip` はデプロイ時に自動生成されます。

## セットアップ概要

### 1. 必要なソフトをインストールする

Git、AWS CLI、Node.jsをインストールし、終わったらターミナル（PowerShell）を再起動してください。PATHを読み直すためです。

```powershell
winget install -e --id Git.Git
winget install -e --id Amazon.AWSCLI
winget install -e --id OpenJS.NodeJS.LTS
```

### 2. 必要なファイルをGitからクローンする

ダウンロードフォルダ直下に作ります。すでにフォルダがある場合、cloneはエラーになりますが、そのままpullで最新に上書きされます（`config.json` などの未追跡ファイルは残ります）。

```powershell
git clone https://github.com/naga0906/alexa-todoist.git $env:USERPROFILE\Downloads\alexa-todoist
cd $env:USERPROFILE\Downloads\alexa-todoist; git pull
```

### 3. スキルを作成する

[Alexa開発者コンソール](https://developer.amazon.com/alexa/console/ask)でスキルを作成します（ロケール: 日本語、モデル: カスタム、ホスティング: Provision your own）。呼び出し名は、他のアプリに誤認されにくい固有名詞がおすすめです。植物の名前（パキラ、カクタスなど）は他のアプリに誤認されたため、作者は苗字（田中、佐藤、小池）を使っています。

### 4. 対話モデルを貼ってビルドする

対話モデルのJSONエディタに `interaction-model.json` の内容を貼り、モデルをビルドします。呼び出し名を変える場合は、JSON内の `invocationName` を書き換えてください。

### 5. Lambdaをデプロイする

#### 5.1 config.jsonを編集

Todoistの「設定 > 連携機能 > 開発者」でAPIトークンを確認し、追加先プロジェクトのIDをWeb版のURL末尾から確認しておきます。

パラメータファイルをコピーして、トークン・スキルID・プロジェクトIDを入れます。

```powershell
Copy-Item config.sample.json config.json
# config.json を編集する
```

リストが複数ある場合は `skill_param` の要素を増やしてください。`skill_name` はメモ用で、どのスキルか分かる名前を書いておくと紐づけを忘れません（スクリプトは読みません）。`config.json` は `.gitignore` に入っているので、編集した内容がcommitされることはありません。

※ デプロイのたびにLambdaの設定をまるごと上書きします。パラメータに入っていないスキルの振り分け設定は消えてしまうため、使っているスキルは毎回すべて `skill_param` に入れてください。

#### 5.2 AWSログイン

```powershell
aws configure   # ログイン: アクセスキーID / シークレット / リージョン us-west-2 / 出力 json
aws sts get-caller-identity   # ログインできているアカウントの確認
```

`aws sts get-caller-identity` は、設定したアクセスキーが有効か、どのAWSアカウントとしてログインできているかを確認するコマンドです。アカウントIDやユーザー名が表示されれば、デプロイ先を間違えていないことの確認になります。

#### 5.3 Lambdaデプロイ

```powershell
.\update-lambda.ps1
```

ランタイムは検証済みの `nodejs26.x` に固定しています（2029年4月までサポート）。上げる場合は `-Runtime nodejs28.x` のように指定し、動作確認してください。

Lambda関数名は既定で `alexa-todoist`、IAMロール名は `alexa-todoist-role` になります。変えたい場合は `-FunctionName '<名前>'` を付けてください（IAMロール名も `<名前>-role` になります）。あとから名前を変えると別の関数が新規作成され、ARNも変わるため、開発者コンソールのエンドポイント設定も貼り直しが必要です。

※ スクリプトが「デジタル署名されていません」という実行ポリシーエラーで止まる場合は、`Unblock-File .\update-lambda.ps1` を実行するか、`Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` で現在のセッションだけ許可してから再実行してください。

### 6. エンドポイントを設定してテストする

実行後に表示されるLambda関数のARNを、開発者コンソールの「ビルド > エンドポイント」のデフォルトエンドポイントに貼ります。その後「テスト」タブで動作確認し、同じAmazonアカウントのEcho実機で試してください。

## トラブルシューティング

「スキルがリクエストに正しく応答できませんでした」と言われる場合は、Lambdaのタイムアウトを疑ってください。既定は3秒で、コールドスタート＋Todoist API呼び出しでは超えることがあります。本リポジトリのデプロイスクリプトでは、タイムアウト10秒・メモリ256MBを設定しています。

トークンとプロジェクトIDはコードには書かず、Lambdaの環境変数に入ります。トークンを記事・スクリーンショット・リポジトリに載せないでください。

## できること／できないこと

できること: 固定プロジェクトに、タスク名だけを追加する
できないこと: 期限・ラベル・優先度の指定、追加先プロジェクトの声での切り替え

タスク名のスロットには `AMAZON.Food` を使っています。幅広い語句の認識が最も良かったためですが、食品以外のタスクでは精度が落ちることがあります。
