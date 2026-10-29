import Foundation

struct DecisionRequest: Sendable {
    let value: JSONValue
    let questions: [String: JSONValue]
    let model: String
    let jev: JevRequest?

    init(_ value: JSONValue, provider: UpstreamProvider, defaultModel: String?) throws {
        if provider == .typeSafe {
            let request = try JevRequest(value, defaultModel: defaultModel)
            self.value = request.value
            questions = request.questions
            model = request.model
            jev = request
            return
        }
        guard var root = value.objectValue, root["state"] != nil, let questions = root["questions"]?.objectValue,
            !questions.isEmpty, questions.values.allSatisfy({ !($0["type"]?.stringValue ?? "").isEmpty }),
            root["stream"] == nil || root["stream"] == .bool(false)
        else { throw FalconError("invalid_request", "Invalid Raven decision request", status: 422) }
        let model = root["model"]?.stringValue ?? defaultModel
        guard let model, !model.isEmpty, root["model"] == nil || root["model"]?.stringValue != nil else {
            throw FalconError("invalid_model", "Invalid Raven model", status: 422)
        }
        root["model"] = .string(model)
        self.value = .object(root)
        self.questions = questions
        self.model = model
        jev = nil
    }
}

struct RavenResponse: Sendable {
    let model: String?
    let inputTokens: Int?
    let outputTokens: Int?
    let refused: Bool

    init(_ value: JSONValue, request: DecisionRequest) throws {
        guard let root = value.objectValue else { throw Self.invalid() }
        let answers = root["answers"]
        let answerValues = answers?.objectValue.map { Array($0.values) } ?? answers?.arrayValue ?? []
        refused =
            root["error"].map { $0 != .null } == true || answerValues.contains { $0["type"]?.stringValue == "refusal" }
        if !refused {
            guard let answers = answers?.objectValue, Set(answers.keys) == Set(request.questions.keys) else {
                throw Self.invalid()
            }
            for (id, question) in request.questions { try Self.validate(answers[id], question: question) }
        }
        if let value = root["model"], value != .null {
            guard let name = value.stringValue, !name.isEmpty else { throw Self.invalid() }
            model = name
        } else {
            model = nil
        }
        inputTokens = Self.tokenCount(root["usage"]?["input_tokens"])
        outputTokens = Self.tokenCount(root["usage"]?["output_tokens"])
    }

    private static func validate(_ answer: JSONValue?, question: JSONValue) throws {
        guard let fields = answer?.objectValue, let type = fields["type"]?.stringValue,
            type == question["type"]?.stringValue
        else { throw invalid() }
        try validateProbability(fields["confidence"])
        switch type {
        case "noul":
            guard let noul = fields["noul"], noul != .null else { throw invalid() }
            try validateProbability(noul)
        case "choice": try validateChoice(fields, question: question)
        case "score": try validateScore(fields, question: question)
        default: throw invalid()
        }
    }

    private static func validateChoice(_ fields: [String: JSONValue], question: JSONValue) throws {
        guard let name = fields["choice"]?.stringValue, question["criteria"]?.objectValue?[name] != nil else {
            throw invalid()
        }
        let keys = question["criteria"]?.objectValue.map { Set($0.keys) }
        try validateDistribution(fields["probabilities"], keys: keys)
    }

    private static func validateScore(_ fields: [String: JSONValue], question: JSONValue) throws {
        guard let levels = question["criteria"]?.arrayValue, let number = fields["score"]?.numberValue, number.isFinite,
            number >= 0, number <= Double(levels.count - 1)
        else { throw invalid() }
        if let legend = fields["legend"], legend != .null {
            guard let values = legend.objectValue, Set(values.keys) == Set((0..<levels.count).map(String.init)),
                levels.enumerated().allSatisfy({ values[String($0.offset)] == $0.element })
            else { throw invalid() }
        }
        try validateDistribution(fields["probabilities"], keys: Set((0..<levels.count).map(String.init)))
    }

    private static func validateDistribution(_ value: JSONValue?, keys: Set<String>?) throws {
        guard let value, value != .null else { return }
        guard let values = value.objectValue, let keys, Set(values.keys) == keys else { throw invalid() }
        let probabilities = values.values.compactMap(\.numberValue)
        guard probabilities.count == values.count, probabilities.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
            abs(probabilities.reduce(0, +) - 1) <= 0.02
        else { throw invalid() }
    }

    private static func validateProbability(_ value: JSONValue?) throws {
        guard let value, value != .null else { return }
        guard let number = value.numberValue, number.isFinite, (0...1).contains(number) else { throw invalid() }
    }

    private static func tokenCount(_ value: JSONValue?) -> Int? {
        guard let count = value?.integerValue, count >= 0 else { return nil }
        return count
    }

    private static func invalid() -> FalconError {
        FalconError("invalid_response", "Invalid Raven decision response", status: 502, outcomeUnknown: true)
    }
}
