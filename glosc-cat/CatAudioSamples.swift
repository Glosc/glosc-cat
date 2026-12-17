//
//  CatAudioSamples.swift
//  glosc-cat
//
//  Created by GitHub Copilot on 2026/3/21.
//

import Foundation

nonisolated struct CatAudioSample: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let intent: String
    let analysisTitle: String
    let semanticEmotion: String
    let semanticNeed: String
    let semanticExplanation: String
    let semanticSuggestion: String
    let fileName: String
    let fileExtension: String
    let attribution: String
    let license: String
    let recommendedTone: CatTone?
    let keywords: [String]

    var bundleURL: URL? {
        let candidateSubdirectories: [String?] = [
            "CatAudio",
            "Resources/CatAudio",
            "Resources",
            nil
        ]

        for subdirectory in candidateSubdirectories {
            if let url = Bundle.main.url(forResource: fileName, withExtension: fileExtension, subdirectory: subdirectory) {
                return url
            }
        }

        return nil
    }

    var fullFileName: String {
        "\(fileName).\(fileExtension)"
    }

    var canPlayInApp: Bool {
        ["mp3", "wav", "m4a", "caf", "aif", "aiff"].contains(fileExtension.lowercased())
    }

    static let builtIn: [CatAudioSample] = [
        CatAudioSample(
            id: "like_you",
            title: "喜欢你",
            intent: "亲近安抚",
            analysisTitle: "低柔呼噜声",
            semanticEmotion: "可能想靠近你",
            semanticNeed: "想靠近你或要一点陪伴",
            semanticExplanation: "声音像轻轻的呼噜。它可能很放松，也可能是在安抚自己，光听声音还分不清。",
            semanticSuggestion: "可以先蹲下来轻声回应，等它主动靠近，再看看它愿不愿意被摸摸。",
            fileName: "clean_purr_whiskers",
            fileExtension: "mp3",
            attribution: "Wikimedia Commons: Whiskers' purr edit.ogg",
            license: "Public Domain",
            recommendedTone: .soothe,
            keywords: ["喜欢", "爱你", "贴贴", "抱抱", "亲亲", "我在这", "陪你", "别怕"]
        ),
        CatAudioSample(
            id: "meal_time",
            title: "来吃饭啦",
            intent: "开饭提醒",
            analysisTitle: "催促短叫",
            semanticEmotion: "有点急切",
            semanticNeed: "想马上吃东西或得到回应",
            semanticExplanation: "它的表达更像明确提醒你留意它，常见于等饭、催你靠近，或希望你立刻看向它的时候。",
            semanticSuggestion: "先看看饭盆、水碗和它常等你的地方，再用短一点、明确一点的回应安抚它。",
            fileName: "hungry_meow_mixkit",
            fileExtension: "mp3",
            attribution: "Mixkit: Domestic cat hungry meow",
            license: "Mixkit License",
            recommendedTone: .call,
            keywords: ["吃饭", "开饭", "吃", "饭饭", "吃东西", "来吃", "吃罐头", "吃零食"]
        ),
        CatAudioSample(
            id: "great_job",
            title: "真棒呀",
            intent: "夸奖鼓励",
            analysisTitle: "轻快喵叫",
            semanticEmotion: "想互动",
            semanticNeed: "想继续被关注和回应",
            semanticExplanation: "这类叫声通常比较平衡，没有特别尖锐的警戒感，更像是在稳定地向你发起互动。",
            semanticSuggestion: "可以顺着它的节奏看向它、叫叫名字，或者给一点轻量回应，让互动继续下去。",
            fileName: "clean_meow_mixkit",
            fileExtension: "mp3",
            attribution: "Mixkit: Sweet kitty meow",
            license: "Mixkit License",
            recommendedTone: .praise,
            keywords: ["真棒", "好棒", "真乖", "好乖", "棒棒", "夸夸", "奖励"]
        ),
        CatAudioSample(
            id: "play_together",
            title: "来玩呀",
            intent: "陪玩邀请",
            analysisTitle: "央求声（音效）",
            semanticEmotion: "像在央求",
            semanticNeed: "可能想引起你的注意",
            semanticExplanation: "这段声音有些像反复的请求。参考音效经过修饰，不一定是在邀请你玩。",
            semanticSuggestion: "先轻声回应，看看它是走向玩具、饭盆，还是只想靠近你。",
            fileName: "begging_meow_mixkit",
            fileExtension: "mp3",
            attribution: "Mixkit: Cartoon kitty begging meow",
            license: "Mixkit License",
            recommendedTone: .play,
            keywords: ["玩", "玩耍", "陪玩", "一起玩", "逗猫棒", "球球", "追追", "玩吧"]
        ),
        CatAudioSample(
            id: "hungry_now",
            title: "我饿啦",
            intent: "催饭表达",
            analysisTitle: "急促求助声",
            semanticEmotion: "可能有点不安",
            semanticNeed: "可能需要你看看它的处境",
            semanticExplanation: "这段叫声听起来有些急，像是在求助。仅凭声音还不能判断具体原因。",
            semanticSuggestion: "先看看它有没有被困住或受到惊吓，留意它的动作和周围环境。",
            fileName: "distressed_meow_mixkit",
            fileExtension: "mp3",
            attribution: "Mixkit: Little cat pain meow",
            license: "Mixkit License",
            recommendedTone: .call,
            keywords: ["饿", "好饿", "肚子饿", "想吃", "给我吃", "快开饭", "饿了"]
        ),
        CatAudioSample(
            id: "come_here",
            title: "过来呀",
            intent: "召唤靠近",
            analysisTitle: "招呼短叫",
            semanticEmotion: "在轻声试探",
            semanticNeed: "想确认你有没有注意它",
            semanticExplanation: "它更像是在发出短促招呼，既没有明显不适，也不像强烈催促，更接近日常的小提醒。",
            semanticSuggestion: "先回应它一声，再观察它是不是会带你走向某个位置，或者继续看着你。",
            fileName: "attention_meow_mixkit",
            fileExtension: "mp3",
            attribution: "Mixkit: Little cat attention meow",
            license: "Mixkit License",
            recommendedTone: .call,
            keywords: ["过来", "来这里", "来这儿", "回来", "靠近", "来呀", "跟我来"]
        ),
        CatAudioSample(
            id: "go_away",
            title: "走开啦",
            intent: "边界提醒",
            analysisTitle: "警戒嘶声",
            semanticEmotion: "有点不安",
            semanticNeed: "需要距离和安全感",
            semanticExplanation: "高摩擦感和高警觉度更明显，常见于它不想被碰、想保持距离，或者正对环境刺激做防御。",
            semanticSuggestion: "先后退一点，给它留出退路和躲藏空间，暂时不要强行互动。",
            fileName: "go_away_hiss",
            fileExtension: "mp3",
            attribution: "Wikimedia Commons: Cat hissing - Zabuhailo.wav",
            license: "CC0",
            recommendedTone: nil,
            keywords: ["走开", "别过来", "不要", "不行", "住手", "离开", "别碰", "别闹"]
        )
    ]

    static func demoSample(for tone: CatTone) -> CatAudioSample {
        builtIn.first(where: { $0.recommendedTone == tone }) ?? builtIn[0]
    }

    static func bestMatch(for text: String, tone: CatTone) -> CatAudioSample {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)

        return builtIn.max { lhs, rhs in
            score(for: lhs, text: normalized, tone: tone) < score(for: rhs, text: normalized, tone: tone)
        } ?? demoSample(for: tone)
    }

    private static func score(for sample: CatAudioSample, text: String, tone: CatTone) -> Int {
        var total = 0

        if sample.recommendedTone == tone {
            total += 8
        }

        for keyword in sample.keywords where text.contains(keyword) {
            total += 6
        }

        if tone == .soothe && sample.id == "like_you" {
            total += 3
        }

        if tone == .praise && sample.id == "great_job" {
            total += 3
        }

        if tone == .play && sample.id == "play_together" {
            total += 3
        }

        return total
    }
}
