const Alexa = require('ask-sdk-core');

// トークンとプロジェクトIDはLambdaの環境変数から読む。コードや記事には直接書かないこと
const TODOIST_API_TOKEN = process.env.TODOIST_API_TOKEN;
const TODOIST_PROJECT_ID = process.env.TODOIST_PROJECT_ID;
// 複数スキルで1つのLambdaを共有する場合の対応表: {"スキルID": "プロジェクトID", ...}
const TODOIST_PROJECT_MAP = JSON.parse(process.env.TODOIST_PROJECT_MAP || '{}');

function resolveProjectId(handlerInput) {
    const applicationId = handlerInput.requestEnvelope.context.System.application.applicationId;
    return TODOIST_PROJECT_MAP[applicationId] || TODOIST_PROJECT_ID;
}

const LaunchRequestHandler = {
    canHandle(handlerInput) {
        return Alexa.getRequestType(handlerInput.requestEnvelope) === 'LaunchRequest';
    },
    handle(handlerInput) {
        const speakOutput = 'トゥドゥイストに追加するタスクを教えてください';
        return handlerInput.responseBuilder
            .speak(speakOutput)
            .reprompt(speakOutput)
            .getResponse();
    }
};

// Todoistにタスクを追加する。失敗したら例外を投げる
async function addTaskToTodoist(sentence, projectId) {
    const response = await fetch('https://api.todoist.com/api/v1/tasks', {
        method: 'POST',
        headers: {
            'Content-Type': 'application/json',
            'Authorization': `Bearer ${TODOIST_API_TOKEN}`
        },
        body: JSON.stringify({
            content: sentence,
            project_id: projectId
        })
    });
    if (!response.ok) {
        throw new Error(`Todoist API error: ${response.status}`);
    }
}

const TodoistIntentHandler = {
    canHandle(handlerInput) {
        return Alexa.getRequestType(handlerInput.requestEnvelope) === 'IntentRequest'
            && Alexa.getIntentName(handlerInput.requestEnvelope) === 'TodoistIntent';
    },
    async handle(handlerInput) {
        const sentence = Alexa.getSlotValue(handlerInput.requestEnvelope, 'SENTENCE_SLOT');

        if (!sentence) {
            return handlerInput.responseBuilder
                .speak('ごめんなさい。聞き取れませんでした。')
                .getResponse();
        }

        try {
            await addTaskToTodoist(sentence, resolveProjectId(handlerInput));
            return handlerInput.responseBuilder
                .speak(`${sentence}をトゥドゥイストに追加しました`)
                .getResponse();
        } catch (error) {
            console.log(`~~~~ Todoist add failed: ${JSON.stringify(error)}`);
            return handlerInput.responseBuilder
                .speak('ごめんなさい。トゥドゥイストへの追加に失敗しました。')
                .getResponse();
        }
    }
};

const HelpIntentHandler = {
    canHandle(handlerInput) {
        return Alexa.getRequestType(handlerInput.requestEnvelope) === 'IntentRequest'
            && Alexa.getIntentName(handlerInput.requestEnvelope) === 'AMAZON.HelpIntent';
    },
    handle(handlerInput) {
        const speakOutput = '追加したいタスクを言ってください。例えば「醤油を追加して」のように言えます。';
        return handlerInput.responseBuilder
            .speak(speakOutput)
            .reprompt(speakOutput)
            .getResponse();
    }
};

const CancelAndStopIntentHandler = {
    canHandle(handlerInput) {
        return Alexa.getRequestType(handlerInput.requestEnvelope) === 'IntentRequest'
            && (Alexa.getIntentName(handlerInput.requestEnvelope) === 'AMAZON.CancelIntent'
                || Alexa.getIntentName(handlerInput.requestEnvelope) === 'AMAZON.StopIntent');
    },
    handle(handlerInput) {
        return handlerInput.responseBuilder
            .speak('さようなら')
            .getResponse();
    }
};

const FallbackIntentHandler = {
    canHandle(handlerInput) {
        return Alexa.getRequestType(handlerInput.requestEnvelope) === 'IntentRequest'
            && Alexa.getIntentName(handlerInput.requestEnvelope) === 'AMAZON.FallbackIntent';
    },
    handle(handlerInput) {
        const speakOutput = 'すみません、よく分かりませんでした。もう一度お願いします。';
        return handlerInput.responseBuilder
            .speak(speakOutput)
            .reprompt(speakOutput)
            .getResponse();
    }
};

const SessionEndedRequestHandler = {
    canHandle(handlerInput) {
        return Alexa.getRequestType(handlerInput.requestEnvelope) === 'SessionEndedRequest';
    },
    handle(handlerInput) {
        console.log(`~~~~ Session ended: ${JSON.stringify(handlerInput.requestEnvelope)}`);
        return handlerInput.responseBuilder.getResponse();
    }
};

const ErrorHandler = {
    canHandle() {
        return true;
    },
    handle(handlerInput, error) {
        console.log(`~~~~ Error handled: ${JSON.stringify(error)}`);
        return handlerInput.responseBuilder
            .speak('すみません、うまくいきませんでした。もう一度試してください。')
            .reprompt('すみません、うまくいきませんでした。もう一度試してください。')
            .getResponse();
    }
};

const skill = Alexa.SkillBuilders.custom()
    .addRequestHandlers(
        LaunchRequestHandler,
        TodoistIntentHandler,
        HelpIntentHandler,
        CancelAndStopIntentHandler,
        FallbackIntentHandler,
        SessionEndedRequestHandler)
    .addErrorHandlers(ErrorHandler)
    .create();

// Node.js 24以降のLambdaランタイムはコールバック形式のハンドラをサポートしないため、
// asyncハンドラで包んでスキルを呼び出す
exports.handler = async (event, context) => skill.invoke(event, context);
