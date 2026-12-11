# alexa-todoist

Alexaに声をかけると、Todoistの決まったプロジェクトにタスクを追加する、個人用のAlexaカスタムスキルです。

「アレクサ、田中で醤油を追加して」のように使います。

## 前提

- **個人用スキルです。一般公開（審査に出して配信）はしないでください。** 自分のTodoistのアクセストークンを使うため、公開すると利用者全員のタスクが自分のTodoistに入ってしまいます。
- Alexa-hostedスキルは2026年12月8日以降、新規作成できません。本リポジトリは、自分のAWSアカウントのLambdaで動かす自己ホスティング前提です。
- AWSアカウントが必要です。Lambdaは毎月100万リクエスト＋400,000GB秒までの無料枠（継続する常時無料枠）があり、この用途では実質0円です。

## 構成

```
alexa-todoist/
├─ deploy.ps1              # AWSリソースの作成とデプロイ (PowerShell + AWS CLI)
├─ interaction-model.json  # Alexa開発者コンソールのJSONエディタに貼る対話モデル
└─ lambda/
   ├─ index.js             # スキルのコード
   └─ package.json         # ask-sdk-core の依存定義
```

`build/` と `function.zip` はデプロイ時に自動生成されます。

## セットアップ概要

1. Alexa開発者コンソールでスキルを作成する（ロケール: 日本語、モデル: カスタム、ホスティング: Provision your own）
2. 対話モデルに `interaction-model.json` の内容を貼り、モデルをビルドする
3. Todoistの「設定 > 連携機能 > 開発者」でAPIトークンを確認し、追加先プロジェクトのIDをWeb版のURL末尾から確認する
4. 対話ログインとデプロイを実行する

```powershell
winget install -e --id Amazon.AWSCLI
winget install -e --id OpenJS.NodeJS.LTS
aws configure   # アクセスキーID / シークレット / リージョン us-west-2 / 出力 json
aws sts get-caller-identity

$env:TODOIST_API_TOKEN = '<TodoistのAPIトークン>'
.\deploy.ps1 -SkillId 'amzn1.ask.skill.<スキルID>' -TodoistProjectId '<プロジェクトID>'
```

5. 実行後に表示されるLambda関数のARNを、開発者コンソールの「ビルド > エンドポイント」のデフォルトエンドポイントに貼る
6. 「テスト」タブで動作確認し、同じAmazonアカウントのEcho実機で試す

トークンとプロジェクトIDはコードには書かず、Lambdaの環境変数に入ります。トークンを記事・スクリーンショット・リポジトリに載せないでください。

## できること／できないこと

できること: 固定プロジェクトに、タスク名だけを追加する
できないこと: 期限・ラベル・優先度の指定、追加先プロジェクトの声での切り替え

タスク名のスロットには `AMAZON.Food` を使っています。幅広い語句の認識が最も良かったためですが、食品以外のタスクでは精度が落ちることがあります。
