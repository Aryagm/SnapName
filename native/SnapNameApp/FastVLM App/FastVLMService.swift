import CoreImage
import FastVLM
import Foundation
import MLX
import MLXLMCommon
import MLXRandom
import MLXVLM

actor FastVLMService {
    private enum LoadState {
        case idle
        case loaded(ModelContainer)
    }

    private let modelConfiguration = FastVLM.modelConfiguration
    private let generateParameters = GenerateParameters(temperature: 0.0)
    private var loadState = LoadState.idle

    init() {
        FastVLM.register(modelFactory: VLMModelFactory.shared)
    }

    func filenameLabel(for imageURL: URL) async throws -> String {
        try await generate(
            imageURL: imageURL,
            prompt: """
            Create a descriptive filename label for this screenshot.
            Return only 4 to 8 lowercase words.
            Use visible facts only: object, app, activity, text, or scene detail.
            Do not use first person words like me, my, myself, we, our.
            Do not guess relationships like friend, coworker, or family.
            No punctuation or explanation.
            Example: video two people colorful striped shirt
            """,
            maxTokens: 40
        )
    }

    func metadataDescription(for imageURL: URL) async throws -> String {
        try await generate(
            imageURL: imageURL,
            prompt: """
            Describe this screenshot in detail for image metadata.
            Use visible facts only. Do not identify private people by name.
            Mention the apparent app, website, document, video, activity, layout, visible text, colors, objects, people, and notable UI elements when present.
            Write one dense paragraph of 3 to 6 sentences. No markdown.
            """,
            maxTokens: 220
        )
    }

    private func load() async throws -> ModelContainer {
        switch loadState {
        case .idle:
            MLX.GPU.set(cacheLimit: 20 * 1024 * 1024)
            let container = try await VLMModelFactory.shared.loadContainer(configuration: modelConfiguration)
            loadState = .loaded(container)
            return container

        case .loaded(let container):
            return container
        }
    }

    private func generate(imageURL: URL, prompt: String, maxTokens: Int) async throws -> String {
        guard let image = CIImage(contentsOf: imageURL) else {
            throw SnapNameError.unreadableImage(imageURL)
        }

        let container = try await load()
        let userInput = UserInput(prompt: .text(prompt), images: [.ciImage(image)])
        MLXRandom.seed(0)

        let result = try await container.perform { context in
            let input = try await context.processor.prepare(input: userInput)
            return try MLXLMCommon.generate(input: input, parameters: generateParameters, context: context) { tokens in
                tokens.count >= maxTokens ? .stop : .more
            }
        }

        return cleanModelOutput(result.output)
    }

    private func cleanModelOutput(_ output: String) -> String {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let firstLine = text.split(whereSeparator: \.isNewline).first {
            text = String(firstLine)
        }

        for prefix in ["filename:", "label:", "description:"] {
            if text.lowercased().hasPrefix(prefix) {
                text.removeFirst(prefix.count)
                break
            }
        }

        return text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\r\"'`"))
    }
}
