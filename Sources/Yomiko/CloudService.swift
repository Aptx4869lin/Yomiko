import Foundation

/// The cloud services Yomiko can use. The raw value names the source in settings.json, the usage counter and the keychain item.
enum CloudService: String, CaseIterable {
    case azure, speechify

    var title: String { self == .azure ? tr("微软 Azure", "Microsoft Azure", "Microsoft Azure") : "Speechify" }
    var name: String { self == .azure ? "Azure" : "Speechify" }
    /// Who receives the text.
    var company: String { self == .azure ? tr("微软", "Microsoft", "Microsoft") : "Speechify" }
    /// Free characters per month. Speechify's is for Simba 3.5; its older models have more.
    var freeCharacters: Int { self == .azure ? AzureSpeech.freeCharacters : SpeechifySpeech.freeCharacters }
    var defaultVoices: [Language: String] { self == .azure ? AzureSpeech.defaultVoices : SpeechifySpeech.defaultVoices }
    var voicesFile: URL { Paths.home.appendingPathComponent("\(rawValue)-voices.json") }
    var usagePage: URL {
        URL(string: self == .azure ? "https://portal.azure.com" : "https://platform.speechify.ai/billing?tab=usage")!
    }

    func billableCharacters(_ chunk: CloudText.Chunk, speed: Double) -> Int {
        self == .azure ? AzureSpeech.billableCharacters(chunk, speed: speed) : SpeechifySpeech.billableCharacters(chunk)
    }
}

/// Sound from a cloud service: a complete file, or 24 kHz 16-bit mono samples that are still arriving.
enum CloudAudio {
    case file(Data)
    case samples(AsyncThrowingStream<Data, Error>)
}
